//! Small, interruptible UI movements. Layout, focus and actions never wait for motion.
use gtk4::{self as gtk, glib, graphene, gsk, prelude::*, subclass::prelude::*};
use std::cell::{Cell, RefCell};

pub fn reduced_motion() -> bool {
    std::env::var("SHELL_SESSION_REDUCED_MOTION").as_deref() == Ok("1")
        || gtk::Settings::default().is_some_and(|s| !s.is_gtk_enable_animations())
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Pose {
    x: f32,
    y: f32,
    alpha: f64,
}
impl Default for Pose {
    fn default() -> Self {
        Self {
            x: 0.0,
            y: 0.0,
            alpha: 1.0,
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Effect {
    Entrance,
    Prompt,
    Press,
    Release,
    Reject,
    Success,
}
impl Effect {
    fn duration(self) -> f64 {
        match self {
            Self::Entrance => 280.0,
            Self::Prompt => 160.0,
            Self::Press => 65.0,
            Self::Release => 180.0,
            Self::Reject | Self::Success => 240.0,
        }
    }
    fn target(self) -> Pose {
        Pose {
            y: match self {
                Self::Press => 1.0,
                Self::Success => -6.0,
                _ => 0.0,
            },
            ..Pose::default()
        }
    }
}

struct Animation {
    effect: Effect,
    from: Pose,
    start: Option<i64>,
    delay: f64,
}
impl Animation {
    fn sample(&self, elapsed: f64) -> Pose {
        let t = ((elapsed - self.delay) / self.effect.duration()).clamp(0.0, 1.0);
        let target = self.effect.target();
        // A single small overshoot on release; exact endpoints avoid residual drift.
        let eased = if self.effect == Effect::Release {
            let u = t - 1.0;
            1.0 + 2.2 * u * u * u + 1.2 * u * u
        } else {
            1.0 - (1.0 - t).powi(3)
        } as f32;
        let mut pose = Pose {
            x: self.from.x + (target.x - self.from.x) * eased,
            y: self.from.y + (target.y - self.from.y) * eased,
            alpha: self.from.alpha
                + (target.alpha - self.from.alpha) * f64::from(eased.clamp(0.0, 1.0)),
        };
        if self.effect == Effect::Reject {
            // Decaying one-cycle nudge; repeated rejections stay within four pixels.
            pose.x = (pose.x + 4.0 * (t * std::f64::consts::TAU).sin() as f32 * (1.0 - t) as f32)
                .clamp(-4.0, 4.0);
        }
        pose
    }
}

mod imp {
    use super::*;

    #[derive(Default)]
    pub struct MotionBin {
        pub(super) child: RefCell<Option<gtk::Widget>>,
        pub(super) pose: Cell<Pose>,
        pub(super) animation: RefCell<Option<Animation>>,
        pub(super) tick: RefCell<Option<gtk::TickCallbackId>>,
    }
    #[glib::object_subclass]
    impl ObjectSubclass for MotionBin {
        const NAME: &'static str = "ShellGreeterMotionBin";
        type Type = super::MotionBin;
        type ParentType = gtk::Widget;
    }
    impl ObjectImpl for MotionBin {
        fn dispose(&self) {
            if let Some(tick) = self.tick.take() {
                tick.remove();
            }
            self.animation.take();
            if let Some(child) = self.child.take() {
                child.unparent();
            }
        }
    }
    impl WidgetImpl for MotionBin {
        fn request_mode(&self) -> gtk::SizeRequestMode {
            self.child
                .borrow()
                .as_ref()
                .map_or(gtk::SizeRequestMode::ConstantSize, |c| c.request_mode())
        }
        fn measure(&self, orientation: gtk::Orientation, for_size: i32) -> (i32, i32, i32, i32) {
            self.child
                .borrow()
                .as_ref()
                .map_or((0, 0, -1, -1), |c| c.measure(orientation, for_size))
        }
        fn size_allocate(&self, width: i32, height: i32, baseline: i32) {
            if let Some(child) = self.child.borrow().as_ref() {
                let pose = self.pose.get();
                let transform =
                    gsk::Transform::new().translate(&graphene::Point::new(pose.x, pose.y));
                child.allocate(width, height, baseline, Some(transform));
            }
        }
        fn snapshot(&self, snapshot: &gtk::Snapshot) {
            if let Some(child) = self.child.borrow().as_ref() {
                snapshot.push_opacity(self.pose.get().alpha);
                self.obj().snapshot_child(child, snapshot);
                snapshot.pop();
            }
        }
        fn unmap(&self) {
            self.obj().settle();
            self.parent_unmap();
        }
    }
}

glib::wrapper! {
    pub struct MotionBin(ObjectSubclass<imp::MotionBin>)
        @extends gtk::Widget,
        @implements gtk::Accessible, gtk::Buildable, gtk::ConstraintTarget;
}
impl MotionBin {
    pub fn new(child: &impl IsA<gtk::Widget>) -> Self {
        let obj: Self = glib::Object::new();
        obj.set_hexpand(child.as_ref().hexpands());
        obj.set_vexpand(child.as_ref().vexpands());
        child.set_parent(&obj);
        obj.imp().child.replace(Some(child.clone().upcast()));
        if let Some(settings) = gtk::Settings::default() {
            let weak = obj.downgrade();
            let handler = settings.connect_gtk_enable_animations_notify(move |_| {
                if reduced_motion()
                    && let Some(obj) = weak.upgrade()
                {
                    obj.settle();
                }
            });
            let handler = RefCell::new(Some(handler));
            obj.connect_destroy(move |_| {
                if let Some(handler) = handler.take() {
                    settings.disconnect(handler);
                }
            });
        }
        obj
    }
    fn set_pose(&self, pose: Pose) {
        self.imp().pose.set(pose);
        self.queue_allocate();
        self.queue_draw();
    }
    pub fn settle(&self) {
        if let Some(tick) = self.imp().tick.take() {
            tick.remove();
        }
        self.imp().animation.take();
        self.set_pose(Pose::default());
    }
    pub fn settle_entrance(&self) {
        let entrance = self
            .imp()
            .animation
            .borrow()
            .as_ref()
            .is_some_and(|a| a.effect == Effect::Entrance);
        if entrance {
            self.settle();
        }
    }
    fn play(&self, effect: Effect, initial: Option<Pose>, delay: f64) {
        if reduced_motion() {
            self.settle();
            return;
        }
        // Interrupt at the current pose, rather than snapping back to the start.
        if self.imp().animation.borrow().is_none()
            && let Some(pose) = initial
        {
            self.set_pose(pose);
        }
        self.imp().animation.replace(Some(Animation {
            effect,
            from: self.imp().pose.get(),
            start: None,
            delay,
        }));
        if self.imp().tick.borrow().is_some() {
            return;
        }
        let tick = self.add_tick_callback(|obj, clock| {
            if reduced_motion() {
                obj.imp().animation.take();
                obj.imp().tick.take();
                obj.set_pose(Pose::default());
                return glib::ControlFlow::Break;
            }
            let (pose, complete) = {
                let mut animation = obj.imp().animation.borrow_mut();
                let Some(a) = animation.as_mut() else {
                    return glib::ControlFlow::Break;
                };
                let start = *a.start.get_or_insert(clock.frame_time());
                let elapsed = (clock.frame_time() - start) as f64 / 1000.0;
                (a.sample(elapsed), elapsed >= a.delay + a.effect.duration())
            };
            obj.set_pose(pose);
            if complete {
                obj.imp().animation.take();
                obj.imp().tick.take();
                glib::ControlFlow::Break
            } else {
                glib::ControlFlow::Continue
            }
        });
        self.imp().tick.replace(Some(tick));
    }
    pub fn entrance(&self, delay_ms: f64) {
        self.play(
            Effect::Entrance,
            Some(Pose {
                y: 12.0,
                alpha: 0.0,
                ..Pose::default()
            }),
            delay_ms,
        );
    }
    pub fn prompt(&self) {
        self.play(
            Effect::Prompt,
            Some(Pose {
                y: 6.0,
                alpha: 0.0,
                ..Pose::default()
            }),
            0.0,
        );
    }
    pub fn reject(&self) {
        self.play(Effect::Reject, None, 0.0);
    }
    pub fn success(&self) {
        self.play(Effect::Success, None, 0.0);
    }
    pub fn button(button: &gtk::Button) -> Self {
        let obj = Self::new(button);
        let weak = obj.downgrade();
        button.connect_state_flags_changed(move |button, previous| {
            let Some(obj) = weak.upgrade() else {
                return;
            };
            let active = button.state_flags().contains(gtk::StateFlags::ACTIVE);
            if active != previous.contains(gtk::StateFlags::ACTIVE) {
                obj.play(
                    if active {
                        Effect::Press
                    } else {
                        Effect::Release
                    },
                    None,
                    0.0,
                );
            }
        });
        // Entry activation and accessible actions may not set GTK's ACTIVE flag.
        let weak = obj.downgrade();
        button.connect_clicked(move |_| {
            if let Some(obj) = weak.upgrade() {
                obj.activate();
            }
        });
        obj
    }
    pub fn activate(&self) {
        self.play(
            Effect::Release,
            Some(Pose {
                y: 1.0,
                ..Pose::default()
            }),
            0.0,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    // Run explicitly inside the same isolated compositor as the protocol smoke test.
    #[test]
    #[ignore = "requires an explicitly isolated Wayland compositor"]
    fn gtk_motion_lifecycle() {
        use std::time::{Duration, Instant};
        assert_eq!(
            std::env::var("WAYLAND_DISPLAY").unwrap(),
            std::env::var("GREETER_TEST_WAYLAND_DISPLAY").unwrap()
        );
        gtk::init().unwrap();
        let settings = gtk::Settings::default().unwrap();
        settings.set_gtk_enable_animations(true);
        let button = gtk::Button::with_label("Continue");
        let motion = MotionBin::button(&button);
        let window = gtk::Window::builder()
            .default_width(300)
            .default_height(100)
            .child(&motion)
            .build();
        window.present();
        let advance = |ms| {
            let end = Instant::now() + Duration::from_millis(ms);
            while Instant::now() < end {
                while glib::MainContext::default().pending() {
                    glib::MainContext::default().iteration(false);
                }
                std::thread::sleep(Duration::from_millis(1));
            }
        };
        advance(100);
        let size = (motion.width(), motion.height());
        let resting_origin = button
            .compute_point(&motion, &graphene::Point::new(0.0, 0.0))
            .unwrap();
        if reduced_motion() {
            motion.entrance(90.0);
            motion.reject();
            motion.activate();
            motion.success();
            assert_eq!(motion.imp().pose.get(), Pose::default());
            assert!(motion.imp().tick.borrow().is_none());
        } else {
            motion.entrance(0.0);
            advance(70);
            let partial = motion.imp().pose.get();
            assert!(partial.y > 0.0 && partial.y < 12.0, "{partial:?}");
            assert!(partial.alpha > 0.0 && partial.alpha < 1.0);
            assert_eq!(size, (motion.width(), motion.height()));
            let origin = button
                .compute_point(&motion, &graphene::Point::new(0.0, 0.0))
                .unwrap();
            assert!(
                (origin.y() - resting_origin.y() - partial.y).abs() < 0.1,
                "origin={origin:?}, pose={partial:?}"
            );
            let picked = motion
                .pick(30.0, f64::from(origin.y()) + 10.0, gtk::PickFlags::DEFAULT)
                .unwrap();
            assert!(picked == button || picked.is_ancestor(&button));
            motion.settle_entrance();
            assert_eq!(motion.imp().pose.get(), Pose::default());
            assert!(motion.imp().tick.borrow().is_none());
            motion.prompt();
            advance(45);
            let before = motion.imp().pose.get();
            motion.reject();
            assert_eq!(motion.imp().pose.get(), before, "interruption jumped");
            advance(350);
            assert_eq!(motion.imp().pose.get(), Pose::default());
            assert!(motion.imp().tick.borrow().is_none());
            for _ in 0..8 {
                button.emit_clicked();
                advance(10);
            }
            advance(250);
            assert_eq!(motion.imp().pose.get(), Pose::default());
            assert!(motion.imp().tick.borrow().is_none());
            motion.entrance(90.0);
            settings.set_gtk_enable_animations(false);
            assert_eq!(motion.imp().pose.get(), Pose::default());
            assert!(motion.imp().tick.borrow().is_none());
            motion.reject();
            assert!(motion.imp().tick.borrow().is_none());
            settings.set_gtk_enable_animations(true);
            motion.success();
            advance(300);
            assert_eq!(motion.imp().pose.get().y, -6.0);
            motion.reject();
        }
        window.close();
        advance(30);
        assert!(motion.imp().tick.borrow().is_none());
        assert_eq!(motion.imp().pose.get(), Pose::default());
    }

    #[test]
    fn effects_settle_and_rejection_is_bounded() {
        for effect in [
            Effect::Entrance,
            Effect::Prompt,
            Effect::Press,
            Effect::Release,
            Effect::Reject,
            Effect::Success,
        ] {
            let from = Pose {
                x: 2.0,
                y: 12.0,
                alpha: 0.2,
            };
            let animation = Animation {
                effect,
                from,
                start: None,
                delay: 45.0,
            };
            assert_eq!(animation.sample(0.0), from);
            let settled = animation.sample(1000.0);
            assert!((settled.x - effect.target().x).abs() < 0.0001);
            assert!((settled.y - effect.target().y).abs() < 0.0001);
            assert!((settled.alpha - 1.0).abs() < 0.0001);
            for ms in 0..400 {
                let pose = animation.sample(f64::from(ms));
                assert!((0.0..=1.0).contains(&pose.alpha));
                if effect == Effect::Reject {
                    assert!(pose.x.abs() <= 4.0);
                }
            }
        }
    }
}

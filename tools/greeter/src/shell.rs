//! Desktop chrome shared by the greeter and the session curtain. Both draw the
//! same wallpaper and rail as the session, so login only swaps their contents.
use crate::motion;
use gtk4::{self as gtk, gdk, glib, prelude::*};
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
    rc::Rc,
};

/// Height of Vigil's rail, including its hairline.
pub const RAIL_HEIGHT: i32 = 44;
pub const ASSETS: &str = "/var/cache/shell-greeter/current";

/// Vigil Auth's palette and panel styling, followed by greeter-only rules.
const STYLE: &str = concat!(
    include_str!("../../vigil-auth/src/fallback.css"),
    include_str!("../../../bar/auth.css"),
    include_str!("style.css")
);

/// Wallpapers by output. Publication keeps per-output images in `outputs/`
/// beside the default; a standalone image, as used at boot, covers everything.
pub struct Wallpapers {
    default: PathBuf,
    textures: RefCell<HashMap<PathBuf, Option<gdk::Texture>>>,
}
impl Wallpapers {
    pub fn new(default: &Path) -> Self {
        // Pin the generation so a concurrent publication cannot mix images.
        let default = match (default.parent().map(fs::canonicalize), default.file_name()) {
            (Some(Ok(parent)), Some(name)) => parent.join(name),
            _ => default.to_path_buf(),
        };
        Self {
            default,
            textures: RefCell::default(),
        }
    }
    fn path(&self, connector: Option<&str>) -> PathBuf {
        connector
            .filter(|name| !name.starts_with('.') && !name.contains('/'))
            .and_then(|name| {
                // Outputs sharing an image are links to it; decode that once.
                fs::canonicalize(self.default.parent()?.join("outputs").join(name)).ok()
            })
            .unwrap_or_else(|| self.default.clone())
    }
    pub fn picture(&self, monitor: &gdk::Monitor) -> Option<gtk::Picture> {
        let load = |path: &Path| {
            self.textures
                .borrow_mut()
                .entry(path.to_path_buf())
                .or_insert_with(|| gdk::Texture::from_filename(path).ok())
                .clone()
        };
        let texture =
            load(&self.path(monitor.connector().as_deref())).or_else(|| load(&self.default))?;
        let picture = gtk::Picture::for_paintable(&texture);
        picture.set_content_fit(gtk::ContentFit::Cover);
        picture.set_can_shrink(true);
        Some(picture)
    }
}

/// An empty rail with the geometry of Vigil's bar.
pub fn rail() -> gtk::CenterBox {
    let rail = gtk::CenterBox::new();
    rail.add_css_class("rail");
    rail.set_height_request(RAIL_HEIGHT);
    rail.set_valign(gtk::Align::Start);
    rail
}

/// Keep a label current for as long as it exists.
pub fn time_label(format: &'static str) -> gtk::Label {
    let label = gtk::Label::new(None);
    let weak = label.downgrade();
    let tick = move || {
        let Some(label) = weak.upgrade() else {
            return glib::ControlFlow::Break;
        };
        if let Ok(text) = glib::DateTime::now_local().and_then(|now| now.format(format)) {
            label.set_label(&text);
        }
        glib::ControlFlow::Continue
    };
    tick();
    glib::timeout_add_seconds_local(1, tick);
    label
}

/// The clock in the place and style of Vigil's clock module.
pub fn clock() -> gtk::Box {
    let clock = gtk::Box::new(gtk::Orientation::Horizontal, 4);
    clock.add_css_class("rail-clock");
    clock.append(&gtk::Image::from_icon_name(
        "preferences-system-time-symbolic",
    ));
    clock.append(&time_label("%H:%M"));
    clock
}

pub fn install_css(display: &gdk::Display, theme: &Path) {
    let base = gtk::CssProvider::new();
    base.connect_parsing_error(|_, section, error| eprintln!("Greeter CSS: {section:?}: {error}"));
    base.load_from_string(STYLE);
    gtk::style_context_add_provider_for_display(
        display,
        &base,
        gtk::STYLE_PROVIDER_PRIORITY_APPLICATION,
    );
    if let Ok(css) = fs::read_to_string(theme) {
        // Generated colors only. A broken generation cannot replace our layout.
        let theme = gtk::CssProvider::new();
        let valid = Rc::new(Cell::new(!css.contains("{{")));
        let errors = valid.clone();
        theme.connect_parsing_error(move |_, _, _| errors.set(false));
        theme.load_from_string(&css);
        if valid.get() {
            gtk::style_context_add_provider_for_display(
                display,
                &theme,
                gtk::STYLE_PROVIDER_PRIORITY_APPLICATION + 1,
            );
        } else {
            eprintln!("Invalid greeter theme; using bundled colors");
        }
    }
    let reduced = gtk::CssProvider::new();
    gtk::style_context_add_provider_for_display(
        display,
        &reduced,
        gtk::STYLE_PROVIDER_PRIORITY_APPLICATION + 2,
    );
    if let Some(settings) = gtk::Settings::default() {
        let update = move |_: &gtk::Settings| {
            reduced.load_from_string(if !motion::reduced_motion() {
                ""
            } else {
                "* { transition: none; animation: none; }"
            })
        };
        update(&settings);
        settings.connect_gtk_enable_animations_notify(update);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn outputs_use_their_own_wallpaper_and_share_links() {
        let temp = tempfile::tempdir().unwrap();
        let root = fs::canonicalize(temp.path()).unwrap();
        let default = root.join("wallpaper");
        fs::write(&default, "").unwrap();
        let wallpapers = Wallpapers::new(&default);
        // A standalone boot image has no per-output directory.
        assert_eq!(wallpapers.path(Some("DP-1")), default);
        fs::create_dir(root.join("outputs")).unwrap();
        fs::write(root.join("outputs/DP-1"), "").unwrap();
        std::os::unix::fs::symlink("../wallpaper", root.join("outputs/DP-2")).unwrap();
        assert_eq!(wallpapers.path(Some("DP-1")), root.join("outputs/DP-1"));
        for name in [Some("DP-2"), Some("gone"), Some("../outputs/DP-1"), None] {
            assert_eq!(wallpapers.path(name), default);
        }
    }

    #[test]
    fn palette_names_match_the_desktop() {
        // Published assets are the desktop's own colors.css. Every color used
        // here has to exist there, or it would silently fall back.
        let desktop = include_str!("../../../matugen/templates/bar-colors.css");
        let roles = ["primary", "on_primary", "tertiary", "error", "surface"];
        for line in STYLE.lines() {
            for word in line.split('@').skip(1) {
                let name: String = word
                    .chars()
                    .take_while(|c| c.is_alphanumeric() || *c == '_')
                    .collect();
                assert!(
                    name == "define"
                        || roles.contains(&name.as_str())
                        || desktop.contains(&format!("@define-color {name} ")),
                    "{name} is missing from the desktop palette"
                );
            }
        }
    }
}

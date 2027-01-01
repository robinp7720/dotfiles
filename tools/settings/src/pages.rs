//! Everything the app can change, grouped by what it affects.
use anyhow::Result;
use serde_json::{Map, Value};

use crate::{
    hyprland, idle, motion, night,
    setting::{Kind, Setting, State},
    vigil,
};

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Owner {
    Vigil,
    Hyprland,
    Idle,
    Night,
    Motion,
}

impl Owner {
    pub const ALL: [Self; 5] = [
        Self::Vigil,
        Self::Hyprland,
        Self::Idle,
        Self::Night,
        Self::Motion,
    ];

    pub fn load(self) -> Result<State> {
        match self {
            Self::Vigil => vigil::load(),
            Self::Hyprland => hyprland::load(),
            Self::Idle => idle::load(),
            Self::Night => night::load(),
            Self::Motion => motion::load(),
        }
    }

    pub fn save(self, patch: Map<String, Value>) -> Result<State> {
        match self {
            Self::Vigil => vigil::save(patch),
            Self::Hyprland => hyprland::save(patch),
            Self::Idle => idle::save(patch),
            Self::Night => night::save(patch),
            Self::Motion => motion::save(patch),
        }
    }

    pub fn available(self) -> bool {
        !matches!(self, Self::Hyprland | Self::Night) || hyprland::available()
    }
}

pub struct Group {
    pub owner: Owner,
    pub title: &'static str,
    pub description: &'static str,
    pub settings: &'static [Setting],
}

pub struct Page {
    pub title: &'static str,
    pub icon: &'static str,
    pub groups: &'static [Group],
}

const fn number(min: f64, max: f64, step: f64) -> Kind {
    Kind::Number {
        min,
        max,
        step,
        digits: 0,
    }
}

const fn setting(
    path: &'static str,
    title: &'static str,
    subtitle: &'static str,
    kind: Kind,
) -> Setting {
    Setting {
        path,
        title,
        subtitle,
        kind,
    }
}

pub const PAGES: &[Page] = &[
    Page {
        title: "Bar",
        icon: "view-list-symbolic",
        groups: &[
            Group {
                owner: Owner::Vigil,
                title: "Layout",
                description: "",
                settings: &[
                    setting(
                        "primary_output",
                        "Main monitor",
                        "Shows the full bar and the login form. Another one takes over while it is unplugged.",
                        Kind::Monitor,
                    ),
                    setting(
                        "modules.full",
                        "Main monitor items",
                        "",
                        Kind::Items {
                            items: &[
                                ("workspaces", "Workspaces"),
                                ("focused_app", "Focused app"),
                                ("focused_title", "Window title"),
                                ("context", "Current activity"),
                                ("critical_warning", "Critical warnings"),
                                ("keyboard_layout", "Keyboard layout"),
                                ("resources", "CPU and memory"),
                                ("ai_usage", "AI usage"),
                                ("network", "Network"),
                                ("bluetooth", "Bluetooth"),
                                ("bluetooth_audio", "Bluetooth audio"),
                                ("power", "Power"),
                                ("notifications", "Notifications"),
                                ("clock", "Clock"),
                            ],
                            movable: &[
                                "keyboard_layout",
                                "resources",
                                "ai_usage",
                                "network",
                                "bluetooth",
                                "bluetooth_audio",
                                "power",
                                "notifications",
                                "clock",
                            ],
                        },
                    ),
                    setting(
                        "modules.reduced",
                        "Other monitor items",
                        "",
                        Kind::Items {
                            items: &[
                                ("workspaces", "Workspaces"),
                                ("focused_app", "Focused app"),
                                ("focused_title", "Window title"),
                                ("critical_warning", "Critical warnings"),
                                ("clock", "Clock"),
                            ],
                            movable: &[],
                        },
                    ),
                ],
            },
            Group {
                owner: Owner::Vigil,
                title: "Suggestions",
                description: "",
                settings: &[
                    setting(
                        "experience.suggestions",
                        "Show suggestions",
                        "",
                        Kind::Switch,
                    ),
                    setting(
                        "routines.enabled",
                        "Learn routines",
                        "Suggests actions you repeat. The history stays on this computer.",
                        Kind::Switch,
                    ),
                ],
            },
        ],
    },
    Page {
        title: "Notifications",
        icon: "preferences-system-notifications-symbolic",
        groups: &[
            Group {
                owner: Owner::Vigil,
                title: "Popups",
                description: "Changes on this page apply after Vigil restarts.",
                settings: &[
                    setting(
                        "notifications.enabled",
                        "Show notifications",
                        "Turn off to use another notification server.",
                        Kind::Switch,
                    ),
                    setting("notifications.sound", "Play a sound", "", Kind::Switch),
                    setting(
                        "notifications.visible_limit",
                        "Popups shown at once",
                        "",
                        number(1.0, 10.0, 1.0),
                    ),
                    setting(
                        "notifications.preview_seconds",
                        "Popup duration",
                        "Seconds",
                        number(1.0, 60.0, 1.0),
                    ),
                ],
            },
            Group {
                owner: Owner::Vigil,
                title: "Inbox",
                description: "",
                settings: &[
                    setting(
                        "notifications.history_days",
                        "Keep for",
                        "Days",
                        number(1.0, 90.0, 1.0),
                    ),
                    setting(
                        "notifications.history_limit",
                        "Keep at most",
                        "Notifications",
                        number(10.0, 1000.0, 10.0),
                    ),
                ],
            },
        ],
    },
    Page {
        title: "Alerts",
        icon: "dialog-warning-symbolic",
        groups: &[
            Group {
                owner: Owner::Vigil,
                title: "Upcoming",
                description: "",
                settings: &[
                    setting(
                        "thresholds.calendar_soon_minutes",
                        "Calendar events",
                        "Minutes before the start",
                        number(0.0, 120.0, 5.0),
                    ),
                    setting(
                        "thresholds.timer_soon_minutes",
                        "Timers",
                        "Minutes before the end",
                        number(0.0, 60.0, 1.0),
                    ),
                ],
            },
            Group {
                owner: Owner::Vigil,
                title: "Battery",
                description: "",
                settings: &[
                    setting(
                        "thresholds.battery_low_percent",
                        "Low battery",
                        "Percent",
                        number(2.0, 100.0, 1.0),
                    ),
                    setting(
                        "thresholds.battery_critical_percent",
                        "Critical battery",
                        "Percent, below the low level",
                        number(1.0, 99.0, 1.0),
                    ),
                ],
            },
            Group {
                owner: Owner::Vigil,
                title: "Commands",
                description: "",
                settings: &[setting(
                    "thresholds.work_completed_seconds",
                    "Report finished commands",
                    "Only those that ran at least this many seconds",
                    number(0.0, 3600.0, 10.0),
                )],
            },
        ],
    },
    Page {
        title: "Idle and lock",
        icon: "system-lock-screen-symbolic",
        groups: &[Group {
            owner: Owner::Idle,
            title: "When you step away",
            description: "Time since your last input. Apps such as video players can hold these off.",
            settings: &[
                setting(
                    "dim_seconds",
                    "Dim the screen",
                    "Also turns off the keyboard light",
                    DELAYS,
                ),
                setting(
                    "lock_seconds",
                    "Lock",
                    "A countdown appears 30 seconds before",
                    DELAYS,
                ),
                setting("screen_off_seconds", "Turn off the screen", "", DELAYS),
                setting("suspend_seconds", "Suspend", "Always locks first", DELAYS),
            ],
        }],
    },
    Page {
        title: "Night light",
        icon: "night-light-symbolic",
        groups: &[Group {
            owner: Owner::Night,
            title: "Warmer colors",
            description: "",
            settings: &[
                setting(
                    "enabled",
                    "Night light",
                    "Also in Quick Settings. Off again after you log out.",
                    Kind::Switch,
                ),
                setting(
                    "kelvin",
                    "Color temperature",
                    "Kelvin. Lower is warmer.",
                    number(2000.0, 5900.0, 100.0),
                ),
            ],
        }],
    },
    Page {
        title: "Windows",
        icon: "focus-windows-symbolic",
        groups: &[
            Group {
                owner: Owner::Hyprland,
                title: "Spacing",
                description: "",
                settings: &[
                    setting(
                        "general.gaps_in",
                        "Gap between windows",
                        "Pixels on each side",
                        number(0.0, 50.0, 1.0),
                    ),
                    setting(
                        "general.gaps_out",
                        "Gap at the screen edge",
                        "Pixels",
                        number(0.0, 100.0, 1.0),
                    ),
                    setting(
                        "general.border_size",
                        "Border width",
                        "Pixels",
                        number(0.0, 10.0, 1.0),
                    ),
                ],
            },
            Group {
                owner: Owner::Hyprland,
                title: "Effects",
                description: "",
                settings: &[setting(
                    "decoration.blur.enabled",
                    "Blur behind transparent windows",
                    "Uses more power",
                    Kind::Switch,
                )],
            },
        ],
    },
    Page {
        title: "Motion",
        icon: "media-playback-start-symbolic",
        groups: &[
            Group {
                owner: Owner::Motion,
                title: "Everywhere",
                description: "",
                settings: &[setting(
                    "reduce",
                    "Reduce motion",
                    "Turns off animation in apps, windows, the bar and TV mode",
                    Kind::Switch,
                )],
            },
            Group {
                owner: Owner::Hyprland,
                title: "Windows",
                description: "",
                settings: &[setting(
                    "animations.enabled",
                    "Animate windows and workspaces",
                    "",
                    Kind::Switch,
                )],
            },
            Group {
                owner: Owner::Vigil,
                title: "Bar",
                description: "",
                settings: &[
                    setting(
                        "experience.motion",
                        "Panel motion",
                        "",
                        Kind::Choice(&[("calm", "Calm"), ("bold", "Bold")]),
                    ),
                    setting(
                        "experience.ambient_motion",
                        "Background motion",
                        "",
                        Kind::Choice(&[
                            ("off", "Off"),
                            ("meaningful", "For status changes"),
                            ("always", "Always"),
                        ]),
                    ),
                ],
            },
        ],
    },
    Page {
        title: "Mouse and touchpad",
        icon: "input-mouse-symbolic",
        groups: &[Group {
            owner: Owner::Hyprland,
            title: "Pointer",
            description: "",
            settings: &[
                setting(
                    "input.sensitivity",
                    "Pointer speed",
                    "From -1 to 1",
                    Kind::Number {
                        min: -1.0,
                        max: 1.0,
                        step: 0.05,
                        digits: 2,
                    },
                ),
                setting(
                    "input.touchpad.natural_scroll",
                    "Natural touchpad scrolling",
                    "Content follows your fingers",
                    Kind::Switch,
                ),
            ],
        }],
    },
];

const DELAYS: Kind = Kind::Delay(&[60, 120, 180, 300, 600, 900, 1200, 1800, 2700, 3600, 7200]);

/// Settings that already have their own editor.
pub struct Tool {
    pub title: &'static str,
    pub subtitle: &'static str,
    pub command: &'static [&'static str],
}

pub const TOOLS: &[Tool] = &[
    Tool {
        title: "Wallpaper and colors",
        subtitle: "Colors follow the wallpaper",
        command: &["Luma", "--mode", "wallpapers"],
    },
    Tool {
        title: "Search",
        subtitle: "Choose “Open settings” in the results",
        command: &["Luma", "--query", "settings"],
    },
    Tool {
        title: "Displays",
        subtitle: "Resolution, scale and position",
        command: &["nwg-displays"],
    },
];

#[cfg(test)]
mod tests {
    use super::*;

    fn paths(owner: Owner) -> Vec<&'static str> {
        let mut paths: Vec<_> = PAGES
            .iter()
            .flat_map(|page| page.groups)
            .filter(|group| group.owner == owner)
            .flat_map(|group| group.settings)
            .map(|setting| setting.path)
            .collect();
        paths.sort();
        paths
    }

    #[test]
    fn rows_match_the_paths_each_backend_can_store() {
        let mut hyprland = crate::hyprland::PATHS.to_vec();
        hyprland.sort();
        assert_eq!(paths(Owner::Hyprland), hyprland);
        assert_eq!(paths(Owner::Idle), crate::idle::NAMES);
        assert_eq!(paths(Owner::Night), crate::night::NAMES);
        assert_eq!(paths(Owner::Motion), [crate::motion::NAME]);
    }
}

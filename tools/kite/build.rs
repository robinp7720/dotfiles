fn main() {
    pkg_config::Config::new()
        .atleast_version("3.52")
        .probe("goa-backend-1.0")
        .expect("Install GNOME Online Accounts with GTK 4 support");
}

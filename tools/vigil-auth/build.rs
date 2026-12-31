fn main() {
    println!("cargo:rerun-if-changed=src/listener.c");
    let lib = pkg_config::probe_library("polkit-agent-1").expect("install polkit");
    cc::Build::new()
        .includes(lib.include_paths)
        .file("src/listener.c")
        .compile("listener");
}

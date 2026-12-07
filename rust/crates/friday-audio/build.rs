use std::{env, fs, path::Path};

fn inputs(path: &Path, builds: &mut (cc::Build, cc::Build)) -> std::io::Result<()> {
    println!("cargo::rerun-if-changed={}", path.display());
    let mut entries = fs::read_dir(path)?.collect::<Result<Vec<_>, _>>()?;
    entries.sort_unstable_by_key(fs::DirEntry::file_name);
    for entry in entries {
        let file = entry.path();
        if entry.file_type()?.is_dir() {
            inputs(&file, builds)?;
        } else {
            println!("cargo::rerun-if-changed={}", file.display());
            if file.extension().is_some_and(|ext| ext == "cc")
                && file
                    .file_name()
                    .is_none_or(|name| name != "sinc_resampler_sse.cc")
            {
                builds.0.file(file);
            } else if file.extension().is_some_and(|ext| ext == "c") {
                builds.1.file(file);
            }
        }
    }
    Ok(())
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let vendor = Path::new("../../../Vendor/WebRTCAEC3");
    let root = vendor.join("Sources/CWebRTCAEC3");
    println!("cargo::rerun-if-changed=build.rs");
    println!(
        "cargo::rerun-if-changed={}",
        vendor.join("Package.swift").display()
    );
    let mut c = cc::Build::new();
    let os = env::var("CARGO_CFG_TARGET_OS")?;
    c.opt_level(2)
        .warnings(false)
        .include("src")
        .include(root.join("webrtc"))
        .include(root.join("abseil"))
        .include(root.join("include"))
        .define("NDEBUG", None)
        .define("WEBRTC_APM_DEBUG_DUMP", "0");
    if os == "windows" {
        // Match sherpa-onnx-sys's prebuilt Windows static-MT-Release libraries.
        c.static_crt(true)
            .define("WEBRTC_WIN", None)
            .define("NOMINMAX", None)
            .define("_USE_MATH_DEFINES", None);
    } else {
        c.define("WEBRTC_POSIX", None).define("_GNU_SOURCE", None);
        c.define(
            if os == "macos" {
                "WEBRTC_MAC"
            } else {
                "WEBRTC_LINUX"
            },
            None,
        );
    }
    let mut build = c.clone();
    build
        .cpp(true)
        .std(if os == "windows" { "c++20" } else { "c++17" })
        .opt_level(2)
        .warnings(false)
        .include(root.join("webrtc"))
        .include(root.join("abseil"))
        .include(root.join("include"))
        .define("WEBRTC_LIBRARY_IMPL", None)
        .define("WEBRTC_APM_DEBUG_DUMP", "0")
        .define("NDEBUG", None);
    match os.as_str() {
        "windows" => {
            build
                .define("WEBRTC_WIN", None)
                .define("NOMINMAX", None)
                .define("WIN32_LEAN_AND_MEAN", None)
                .flag("/FIaec_build_config.h")
                .flag_if_supported("/EHsc")
                .flag_if_supported("/bigobj")
                .file("src/win_int128.cc");
            println!("cargo::rerun-if-changed=src/win_int128.cc");
            println!("cargo::rustc-link-lib=winmm");
        }
        os => {
            build
                .define("WEBRTC_POSIX", None)
                .define("_GNU_SOURCE", None)
                .flag("-include")
                .flag("aec_build_config.h");
            if os == "macos" {
                build.define("WEBRTC_MAC", None);
            } else if os == "linux" {
                build.define("WEBRTC_LINUX", None);
            }
        }
    }
    println!("cargo::rerun-if-changed=src/aec_build_config.h");
    let mut builds = (build, c);
    inputs(&root, &mut builds)?;
    builds.0.try_compile("friday-webrtc-aec3")?;
    builds.1.try_compile("friday-webrtc-c")?;
    Ok(())
}

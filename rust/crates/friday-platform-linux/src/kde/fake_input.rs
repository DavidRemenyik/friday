pub(super) mod protocol {
    #[expect(
        clippy::single_component_path_imports,
        reason = "wayland_scanner::generate_client_code! references super::wayland_client"
    )]
    use wayland_client;

    pub(super) mod __interfaces {
        wayland_scanner::generate_interfaces!("protocols/fake-input.xml");
    }
    use self::__interfaces::ORG_KDE_KWIN_FAKE_INPUT_INTERFACE;

    wayland_scanner::generate_client_code!("protocols/fake-input.xml");
}

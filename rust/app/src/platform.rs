use friday_platform::{Input, PlatformError, Screen};

pub(crate) struct Host {
    screen: Box<dyn Screen>,
    input: Box<dyn Input>,
}

impl std::fmt::Debug for Host {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Host").finish_non_exhaustive()
    }
}

impl Host {
    #[cfg_attr(
        windows,
        expect(
            clippy::unnecessary_wraps,
            reason = "Linux desktop detection and unsupported targets return Err"
        )
    )]
    pub(crate) fn connect() -> Result<Self, PlatformError> {
        #[cfg(target_os = "linux")]
        {
            let desktop = friday_platform_linux::Desktop::detect()?;
            Ok(Self {
                screen: desktop.screen(),
                input: desktop.input(),
            })
        }
        #[cfg(windows)]
        {
            Ok(Self {
                screen: Box::new(friday_platform_windows::WindowsScreen),
                input: Box::new(friday_platform_windows::WindowsInput),
            })
        }
        #[cfg(not(any(target_os = "linux", windows)))]
        {
            Err(PlatformError::unsupported(
                "platform",
                "only Windows and Linux provide friday-platform implementations",
            ))
        }
    }

    pub(crate) fn screen(&self) -> &dyn Screen {
        &*self.screen
    }

    pub(crate) fn input(&self) -> &dyn Input {
        &*self.input
    }
}

use friday_platform::{Display, DisplayId, PlatformError, Rect};
use wayland_client::globals::{GlobalList, GlobalListContents, registry_queue_init};
use wayland_client::protocol::{wl_output, wl_registry};
use wayland_client::{Connection, Dispatch, EventQueue, QueueHandle, delegate_noop};
use wayland_protocols::xdg::xdg_output::zv1::client::{zxdg_output_manager_v1, zxdg_output_v1};

use crate::invalid;

const WHAT: &str = "Wayland displays";

pub(super) struct Outputs {
    pub(super) globals: GlobalList,
    pub(super) queue: EventQueue<State>,
    entries: Vec<Output>,
}

pub(super) struct Output {
    pub(super) display: Display,
    pub(super) proxy: wl_output::WlOutput,
}

#[derive(Default)]
pub(super) struct State(Vec<OutputInfo>);

#[derive(Default)]
struct OutputInfo {
    name: Option<String>,
    proxy: Option<wl_output::WlOutput>,
    logical_origin: Option<(i32, i32)>,
    logical_size: Option<(i32, i32)>,
    scale: Option<i32>,
    physical_size: Option<(i32, i32)>,
    rotated: bool,
    id: u32,
}

impl Outputs {
    pub(super) fn connect() -> Result<Self, PlatformError> {
        let conn =
            Connection::connect_to_env().map_err(|error| PlatformError::failed(WHAT, error))?;
        let (globals, mut queue) = registry_queue_init::<State>(&conn)
            .map_err(|error| PlatformError::failed(WHAT, error))?;
        let qh = queue.handle();
        let manager: zxdg_output_manager_v1::ZxdgOutputManagerV1 = globals
            .bind(&qh, 2..=3, ())
            .map_err(|error| PlatformError::unsupported(WHAT, error.to_string()))?;
        let mut state = State::default();
        for global in globals.contents().clone_list() {
            if global.interface != "wl_output" || global.version < 2 {
                continue;
            }
            let proxy =
                globals
                    .registry()
                    .bind(global.name, global.version.min(4), &qh, state.0.len());
            manager.get_xdg_output(&proxy, &qh, state.0.len());
            state.0.push(OutputInfo {
                proxy: Some(proxy),
                id: global.name,
                ..OutputInfo::default()
            });
        }
        queue
            .roundtrip(&mut state)
            .map_err(|error| PlatformError::failed(WHAT, error))?;
        let entries = state
            .0
            .into_iter()
            .map(OutputInfo::finish)
            .collect::<Result<_, _>>()?;
        Ok(Self {
            globals,
            queue,
            entries,
        })
    }

    pub(super) fn displays(&self) -> Vec<Display> {
        self.entries
            .iter()
            .map(|output| output.display.clone())
            .collect()
    }

    pub(super) fn get(&self, id: DisplayId) -> Result<&Output, PlatformError> {
        self.entries
            .iter()
            .find(|output| output.display.id == id)
            .ok_or_else(|| invalid(WHAT, "the selected display no longer exists"))
    }

    pub(super) fn by_name(&self, name: &str) -> Option<&Output> {
        self.entries
            .iter()
            .find(|output| output.display.name == name)
    }

    pub(super) fn select(&self, id: Option<DisplayId>) -> Result<&Output, PlatformError> {
        match (id, self.entries.as_slice()) {
            (Some(id), _) => self.get(id),
            (None, [output]) => Ok(output),
            (None, []) => Err(invalid(WHAT, "the compositor has no outputs")),
            (None, _) => Err(PlatformError::unsupported(
                WHAT,
                "select an explicit display",
            )),
        }
    }

    pub(super) fn at(&self, (x, y): (f64, f64)) -> Result<&Output, PlatformError> {
        self.entries
            .iter()
            .find(|output| {
                let bounds = output.display.bounds;
                x >= bounds.x
                    && x < bounds.x + bounds.width
                    && y >= bounds.y
                    && y < bounds.y + bounds.height
            })
            .ok_or_else(|| invalid(WHAT, "pointer is not on an output"))
    }
}

impl OutputInfo {
    fn finish(self) -> Result<Output, PlatformError> {
        let (x, y) = self
            .logical_origin
            .ok_or_else(|| invalid(WHAT, "missing output origin"))?;
        let (width, height) = self
            .logical_size
            .filter(|&(w, h)| w > 0 && h > 0)
            .ok_or_else(|| invalid(WHAT, "missing logical output size"))?;
        let scale = self.physical_size.map_or_else(
            || f64::from(self.scale.unwrap_or(1)),
            |(w, h)| f64::from(if self.rotated { h } else { w }) / f64::from(width),
        );
        Ok(Output {
            proxy: self
                .proxy
                .ok_or_else(|| invalid(WHAT, "missing output proxy"))?,
            display: Display {
                id: DisplayId(self.id),
                name: self
                    .name
                    .ok_or_else(|| invalid(WHAT, "missing output name"))?,
                bounds: Rect {
                    x: f64::from(x),
                    y: f64::from(y),
                    width: f64::from(width),
                    height: f64::from(height),
                },
                scale,
            },
        })
    }
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(
        _: &mut Self,
        _: &wl_registry::WlRegistry,
        _: wl_registry::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

delegate_noop!(State: ignore zxdg_output_manager_v1::ZxdgOutputManagerV1);

impl Dispatch<wl_output::WlOutput, usize> for State {
    fn event(
        state: &mut Self,
        _: &wl_output::WlOutput,
        event: wl_output::Event,
        index: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let Some(info) = state.0.get_mut(*index) else {
            return;
        };
        match event {
            wl_output::Event::Name { name } => info.name = Some(name),
            wl_output::Event::Scale { factor } => info.scale = Some(factor),
            wl_output::Event::Mode {
                flags: wayland_client::WEnum::Value(flags),
                width,
                height,
                ..
            } if flags.contains(wl_output::Mode::Current) => {
                info.physical_size = Some((width, height));
            }
            wl_output::Event::Geometry {
                transform: wayland_client::WEnum::Value(transform),
                ..
            } => {
                use wl_output::Transform;
                info.rotated = matches!(
                    transform,
                    Transform::_90 | Transform::_270 | Transform::Flipped90 | Transform::Flipped270
                );
            }
            _ => {}
        }
    }
}

impl Dispatch<zxdg_output_v1::ZxdgOutputV1, usize> for State {
    fn event(
        state: &mut Self,
        _: &zxdg_output_v1::ZxdgOutputV1,
        event: zxdg_output_v1::Event,
        index: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        let Some(info) = state.0.get_mut(*index) else {
            return;
        };
        match event {
            zxdg_output_v1::Event::LogicalPosition { x, y } => info.logical_origin = Some((x, y)),
            zxdg_output_v1::Event::LogicalSize { width, height } => {
                info.logical_size = Some((width, height));
            }
            zxdg_output_v1::Event::Name { name } => info.name = Some(name),
            _ => {}
        }
    }
}

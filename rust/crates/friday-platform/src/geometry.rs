#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct DisplayId(pub u32);

/// A rectangle in desktop pixels, origin at the top left of the whole desktop.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// A point on the 0 to 1000 grid of one display: the space models aim in.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct GridPoint {
    x: f64,
    y: f64,
}

impl GridPoint {
    pub const MAX: f64 = 1000.0;

    /// Clamps onto the grid. `None` when a coordinate is not a number.
    pub fn new(x: f64, y: f64) -> Option<Self> {
        (x.is_finite() && y.is_finite()).then(|| Self {
            x: x.clamp(0.0, Self::MAX),
            y: y.clamp(0.0, Self::MAX),
        })
    }

    pub const fn x(self) -> f64 {
        self.x
    }

    pub const fn y(self) -> f64 {
        self.y
    }

    pub fn desktop_pixel(self, bounds: Rect) -> (f64, f64) {
        (
            bounds.x + bounds.width * self.x / Self::MAX,
            bounds.y + bounds.height * self.y / Self::MAX,
        )
    }
}

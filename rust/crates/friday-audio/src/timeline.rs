use std::time::Instant;

use cpal::StreamInstant;

use crate::{CAPTURE_RATE, CaptureFrame};

const SECOND: usize = CAPTURE_RATE as usize;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct Stamp(i64);

impl Stamp {
    pub(crate) const ZERO: Self = Self(0);

    pub(crate) fn offset(self, count: usize) -> Self {
        Self(
            self.0
                .saturating_add(i64::try_from(count).unwrap_or(i64::MAX)),
        )
    }

    pub(crate) fn at(epoch: Instant, callback: StreamInstant, sample: StreamInstant) -> Self {
        let host_ns = i128::try_from(epoch.elapsed().as_nanos()).unwrap_or(i128::MAX);
        let callback = i128::try_from(callback.as_nanos()).unwrap_or(i128::MAX);
        let sample = i128::try_from(sample.as_nanos()).unwrap_or(i128::MAX);
        let ns = host_ns.saturating_add(sample - callback);
        Self(
            i64::try_from(ns.saturating_mul(i128::from(CAPTURE_RATE)) / 1_000_000_000)
                .unwrap_or(if ns < 0 { i64::MIN } else { i64::MAX }),
        )
    }

    pub(crate) const fn advance(self) -> Self {
        Self(self.0.saturating_add(1))
    }

    fn slot(self) -> usize {
        let second = i64::from(CAPTURE_RATE);
        usize::try_from(self.0.rem_euclid(second)).unwrap_or_default()
    }
}

#[derive(Debug, Default)]
pub(crate) struct Timeline {
    next: Option<Stamp>,
}

impl Timeline {
    pub(crate) const fn new() -> Self {
        Self { next: None }
    }

    pub(crate) fn place(&mut self, observed: Stamp) -> Stamp {
        let placed = self
            .next
            .filter(|next| next.0.abs_diff(observed.0) < 1_600)
            .unwrap_or(observed);
        self.next = Some(placed);
        placed
    }

    pub(crate) const fn take(&mut self, stamp: &mut Stamp) -> Stamp {
        let current = *stamp;
        *stamp = stamp.advance();
        self.next = Some(*stamp);
        current
    }
}

#[derive(Debug)]
pub(crate) struct Reference(Box<[(Option<Stamp>, f32)]>);

impl Reference {
    pub(crate) fn new() -> Self {
        Self(vec![(None, 0.0); SECOND].into_boxed_slice())
    }

    pub(crate) fn insert(&mut self, stamp: Stamp, sample: f32) {
        if let Some(slot) = self.0.get_mut(stamp.slot()) {
            *slot = (Some(stamp), sample);
        }
    }

    pub(crate) fn paired(&self, mut stamp: Stamp) -> CaptureFrame {
        std::array::from_fn(|_| {
            let value = self
                .0
                .get(stamp.slot())
                .filter(|(candidate, _)| *candidate == Some(stamp))
                .map_or(0.0, |(_, sample)| *sample);
            stamp = stamp.advance();
            value
        })
    }
}

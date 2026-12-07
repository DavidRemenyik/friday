use std::sync::mpsc::{self, TryRecvError};
use std::time::Duration;

use friday_platform::{PlatformError, TalkKey};
use tokio::sync::mpsc::Sender;
use tokio::time::{Instant, sleep_until};

use super::{Gesture, GestureEvent, Route};

// The platform only exposes a blocking std receiver. Poll it without a bridge thread
// so dropping this future also drops the platform's listening guard.
const EDGE_POLL: Duration = Duration::from_millis(5);

pub async fn drive(
    key: &dyn TalkKey,
    mut route_at_press: impl FnMut() -> Route,
    events: Sender<GestureEvent>,
) -> Result<(), PlatformError> {
    let (sender, receiver) = mpsc::channel();
    let _listening = key.listen(sender)?;
    let mut gesture = Gesture::default();
    let mut disconnected = false;
    loop {
        match receiver.try_recv() {
            Ok(edge) => {
                for event in gesture.feed(edge, &mut route_at_press) {
                    if events.send(event).await.is_err() {
                        return Ok(());
                    }
                }
                continue;
            }
            Err(TryRecvError::Disconnected) => disconnected = true,
            Err(TryRecvError::Empty) => (),
        }

        let now = Instant::now();
        if let Some(event) = gesture.tick(now.into_std()) {
            if events.send(event).await.is_err() {
                return Ok(());
            }
        }
        if disconnected {
            return Ok(());
        }
        let poll = now + EDGE_POLL;
        let next = gesture
            .deadline()
            .map_or(poll, |deadline| poll.min(Instant::from_std(deadline)));
        tokio::select! {
            () = events.closed() => return Ok(()),
            () = sleep_until(next) => (),
        }
    }
}

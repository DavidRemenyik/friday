use std::time::{Duration, Instant};

use friday_core::selftest::SelftestContext;

use crate::island_heads::{
    DEFAULT_HEAD_HEIGHT, DEFAULT_HEAD_WIDTH, DropEdge, HeadStack, READ_AFTER, ScreenRect,
    StackContext,
};

const MAC_HEAD_GAP: f64 = 8.0;

pub(crate) fn run(_ctx: &SelftestContext) -> bool {
    let visible = ScreenRect {
        x: 0.0,
        y: 0.0,
        width: 1440.0,
        height: 900.0,
    };
    let friday_edge = DropEdge::Right;
    let friday_frame = ScreenRect {
        x: visible.max_x() - DEFAULT_HEAD_WIDTH,
        y: 420.0,
        width: DEFAULT_HEAD_WIDTH,
        height: DEFAULT_HEAD_HEIGHT,
    };
    let zoo_edge = DropEdge::Left;
    let zoo_frame = ScreenRect {
        x: visible.x,
        y: 410.0,
        width: 48.0,
        height: 80.0,
    };
    let ctx = StackContext {
        friday_edge,
        screen_id: "primary".to_owned(),
        visible,
        zoo_edge: Some(zoo_edge),
        zoo_frame,
        mouse: None,
    };

    let mut stack = HeadStack::default();
    if !check_count(&mut stack, 3, &ctx, friday_frame, Some(zoo_frame)) {
        return false;
    }
    if !check_count(&mut stack, 12, &ctx, friday_frame, None) {
        return false;
    }

    let now = Instant::now();
    let Some(first_claim) = stack.claim_head_card("task-1", true, now) else {
        eprintln!("subagents-heads: explicit claim failed");
        return false;
    };
    if !first_claim.is_empty() {
        eprintln!("subagents-heads: first claim closed unexpected heads");
        return false;
    }
    let later = now + READ_AFTER + Duration::from_secs(1);
    let Some(second_claim) = stack.claim_head_card("task-2", true, later) else {
        eprintln!("subagents-heads: second explicit claim failed");
        return false;
    };
    if second_claim.len() != 1
        || second_claim
            .first()
            .is_none_or(|c| c.id != "task-1" || !c.dismiss_viewed_finished)
    {
        eprintln!("subagents-heads: 5s read mark on handoff card switch failed: {second_claim:?}");
        return false;
    }

    for i in 1..=12 {
        stack.leave_head(&format!("task-{i}"), &ctx);
    }
    if !stack.heads().is_empty() {
        eprintln!("subagents-heads: leave_head did not empty stack");
        return false;
    }
    println!("subagents-heads: 3-clear-of-zoo=ok 12-stacked=ok claim-5s=ok");
    true
}

fn check_count(
    stack: &mut HeadStack,
    count: usize,
    ctx: &StackContext,
    friday_frame: ScreenRect,
    zoo_frame: Option<ScreenRect>,
) -> bool {
    let start = stack.heads().len() + 1;
    for i in start..=count {
        stack.install_head(&format!("task-{i}"), ctx);
    }
    let heads = stack.heads();
    if heads.len() != count {
        eprintln!(
            "subagents-heads: expected {count} heads, got {}",
            heads.len()
        );
        return false;
    }
    let mut frames: Vec<ScreenRect> = heads.iter().map(|h| h.frame).collect();
    frames.push(friday_frame);
    if let Some(z) = zoo_frame {
        frames.push(z);
    }
    let all_non_empty = frames.iter().all(|f| !f.is_empty());
    let all_opposite = heads.iter().all(|h| h.placement.edge != ctx.friday_edge);
    let mut apart = true;
    for (a, fa) in frames.iter().enumerate() {
        for (b, fb) in frames.iter().enumerate().skip(a + 1) {
            if fa.intersects(*fb) {
                apart = false;
                eprintln!("subagents-heads: overlap between {a} ({fa:?}) and {b} ({fb:?})");
            }
        }
    }
    let mut stacked: Vec<ScreenRect> = heads.iter().map(|h| h.frame).collect();
    stacked.sort_by(|a, b| a.y.total_cmp(&b.y));
    let spaced = count > 3
        || stacked
            .iter()
            .zip(stacked.iter().skip(1))
            .all(|(a, b)| b.y - (a.y + a.height) >= MAC_HEAD_GAP - 0.01);
    if !spaced {
        eprintln!("subagents-heads: heads closer than {MAC_HEAD_GAP} pt: {stacked:?}");
    }
    all_non_empty && all_opposite && apart && spaced
}

use std::fmt::Write as _;

use jiff::Timestamp;
use jiff::civil::{Date, DateTime, Weekday};
use jiff::tz::TimeZone;

pub fn system_zone() -> TimeZone {
    TimeZone::try_system().unwrap_or(TimeZone::UTC)
}

pub fn zone_identifier(zone: &TimeZone) -> String {
    zone.iana_name().unwrap_or("UTC").to_owned()
}

pub fn parse_iana_zone(name: &str) -> Option<TimeZone> {
    let trimmed = name.trim();
    if trimmed.is_empty() {
        return None;
    }
    let tz = TimeZone::get(trimmed).ok()?;
    tz.iana_name()?;
    Some(tz)
}

pub fn say(
    title: &str,
    start: Timestamp,
    end: Timestamp,
    zone: &TimeZone,
    home: &TimeZone,
    guests: &[String],
) -> String {
    let s = zone.to_datetime(start);
    let e = zone.to_datetime(end);
    let finish = if s.date() == e.date() {
        format!("{}:{:02}", e.hour(), e.minute())
    } else {
        format_day_short_hour(e)
    };
    let mut line = format!("{title}, {} to {finish}", format_day_short_hour(s));
    let z_id = zone_identifier(zone);
    if z_id != zone_identifier(home) {
        let _written = write!(line, " {z_id} time");
    }
    if !guests.is_empty() {
        let _written = write!(line, ", with {}", guests.join(", "));
    }
    line.push('.');
    line
}

pub fn spoken(start: Timestamp, end: Timestamp, zone: &TimeZone) -> String {
    let s = zone.to_datetime(start);
    let e = zone.to_datetime(end);
    let finish = if s.date() == e.date() {
        format!("{:02}:{:02}", e.hour(), e.minute())
    } else {
        format_day_full(e)
    };
    format!(
        "{} to {finish}, {} time",
        format_day_full(s),
        zone_identifier(zone)
    )
}

pub fn compact_stamp(ts: Timestamp, zone: &TimeZone) -> String {
    let dt = zone.to_datetime(ts);
    format!(
        "{:04}{:02}{:02}T{:02}{:02}{:02}",
        dt.year(),
        dt.month(),
        dt.day(),
        dt.hour(),
        dt.minute(),
        dt.second()
    )
}

pub fn rfc3339_stamp(ts: Timestamp, zone: &TimeZone) -> String {
    let offset = zone.to_offset(ts);
    let dt = offset.to_datetime(ts);
    let secs = offset.seconds();
    let suffix = if secs == 0 {
        "Z".to_owned()
    } else {
        let sign = if secs >= 0 { '+' } else { '-' };
        let abs = secs.unsigned_abs();
        let hours = abs / 3600;
        let mins = (abs % 3600) / 60;
        format!("{sign}{hours:02}:{mins:02}")
    };
    format!(
        "{:04}-{:02}-{:02}T{:02}:{:02}:{:02}{suffix}",
        dt.year(),
        dt.month(),
        dt.day(),
        dt.hour(),
        dt.minute(),
        dt.second()
    )
}

pub fn parse_local(value: &str, zone: &TimeZone, allow_space: bool) -> Option<Timestamp> {
    let trimmed = value.trim();
    let (date_str, time_str) = trimmed.split_once('T').or_else(|| {
        if allow_space {
            trimmed.split_once(' ')
        } else {
            None
        }
    })?;
    let mut dp = date_str.split('-');
    let year: i16 = dp.next()?.parse().ok()?;
    let month: i8 = dp.next()?.parse().ok()?;
    let day: i8 = dp.next()?.parse().ok()?;
    if dp.next().is_some() {
        return None;
    }
    let mut tp = time_str.split(':');
    let hour: i8 = tp.next()?.parse().ok()?;
    let minute: i8 = tp.next()?.parse().ok()?;
    let second: i8 = match tp.next() {
        Some(s) => s.parse().ok()?,
        None => 0,
    };
    if tp.next().is_some() {
        return None;
    }
    let date = Date::new(year, month, day).ok()?;
    let dt = DateTime::new(
        date.year(),
        date.month(),
        date.day(),
        hour,
        minute,
        second,
        0,
    )
    .ok()?;
    zone.to_timestamp(dt).ok()
}

pub fn is_email(value: &str) -> bool {
    let Some((local, domain)) = value.split_once('@') else {
        return false;
    };
    if local.is_empty() || domain.is_empty() || domain.contains('@') {
        return false;
    }
    let bad = |s: &str| {
        s.chars()
            .any(|c| c.is_whitespace() || matches!(c, ',' | '<' | '>' | '"'))
    };
    if bad(local) || bad(domain) {
        return false;
    }
    let Some((host, tld)) = domain.rsplit_once('.') else {
        return false;
    };
    !host.is_empty() && !tld.is_empty()
}

fn format_day_short_hour(dt: DateTime) -> String {
    format!(
        "{} {} {}, {}:{:02}",
        weekday_name(dt.weekday()),
        dt.day(),
        month_name(dt.month()),
        dt.hour(),
        dt.minute()
    )
}

fn format_day_full(dt: DateTime) -> String {
    format!(
        "{} {} {} {:04}, {:02}:{:02}",
        weekday_name(dt.weekday()),
        dt.day(),
        month_name(dt.month()),
        dt.year(),
        dt.hour(),
        dt.minute()
    )
}

const fn weekday_name(day: Weekday) -> &'static str {
    match day {
        Weekday::Monday => "Monday",
        Weekday::Tuesday => "Tuesday",
        Weekday::Wednesday => "Wednesday",
        Weekday::Thursday => "Thursday",
        Weekday::Friday => "Friday",
        Weekday::Saturday => "Saturday",
        Weekday::Sunday => "Sunday",
    }
}

const fn month_name(month: i8) -> &'static str {
    match month {
        1 => "January",
        2 => "February",
        3 => "March",
        4 => "April",
        5 => "May",
        6 => "June",
        7 => "July",
        8 => "August",
        9 => "September",
        10 => "October",
        11 => "November",
        12 => "December",
        _ => "",
    }
}

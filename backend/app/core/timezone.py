from datetime import UTC, date, datetime, time, timedelta, tzinfo
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError


class _EuropeParisFallbackTz(tzinfo):
    """Exact EU Central European Time (CET UTC+1 / CEST UTC+2) fallback.

    Used only on host environments (e.g. dev Windows without the `tzdata` package)
    where ZoneInfo('Europe/Paris') is unavailable.
    """

    @staticmethod
    def _last_sunday_utc(year: int, month: int) -> datetime:
        # Last day of month, then step back to Sunday (weekday == 6) at 01:00 UTC.
        if month == 12:
            last_day = date(year + 1, 1, 1) - timedelta(days=1)
        else:
            last_day = date(year, month + 1, 1) - timedelta(days=1)
        offset_to_sunday = (last_day.weekday() + 1) % 7
        sunday = last_day - timedelta(days=offset_to_sunday)
        return datetime(sunday.year, sunday.month, sunday.day, 1, 0, tzinfo=UTC)

    def _is_dst(self, dt: datetime | None) -> bool:
        if dt is None:
            return False
        naive_utc = dt.replace(tzinfo=None)
        # Convert wall clock approximation using standard CET offset (+1h)
        approx_utc = naive_utc.replace(tzinfo=UTC) - timedelta(hours=1)
        dst_start = self._last_sunday_utc(approx_utc.year, 3)
        dst_end = self._last_sunday_utc(approx_utc.year, 10)
        return dst_start <= approx_utc < dst_end

    def utcoffset(self, dt: datetime | None) -> timedelta:
        return timedelta(hours=2 if self._is_dst(dt) else 1)

    def dst(self, dt: datetime | None) -> timedelta:
        return timedelta(hours=1 if self._is_dst(dt) else 0)

    def tzname(self, dt: datetime | None) -> str:
        return "CEST" if self._is_dst(dt) else "CET"

    def fromutc(self, dt: datetime) -> datetime:
        # Exact UTC -> Europe/Paris conversion with zero ambiguity around DST transitions.
        utc_dt = dt.replace(tzinfo=UTC)
        dst_start = self._last_sunday_utc(utc_dt.year, 3)
        dst_end = self._last_sunday_utc(utc_dt.year, 10)
        offset = timedelta(hours=2 if dst_start <= utc_dt < dst_end else 1)
        return (utc_dt + offset).replace(tzinfo=self)


def _load_app_tz() -> tzinfo:
    try:
        return ZoneInfo("Europe/Paris")
    except ZoneInfoNotFoundError:
        return _EuropeParisFallbackTz()


APP_TZ: tzinfo = _load_app_tz()


def local_now() -> datetime:
    """Return current timezone-aware datetime in Europe/Paris."""
    return datetime.now(APP_TZ)


def local_today() -> date:
    """Return today's calendar date in Europe/Paris."""
    return local_now().date()


def to_local_date(dt: datetime) -> date:
    """Convert any aware datetime (e.g. UTC) to its Europe/Paris calendar date."""
    if dt.tzinfo is None:
        return dt.replace(tzinfo=APP_TZ).date()
    return dt.astimezone(APP_TZ).date()


def local_day_start(day: date) -> datetime:
    """Return 00:00:00.000000 in Europe/Paris for the given calendar date."""
    return datetime.combine(day, time.min, tzinfo=APP_TZ)


def local_day_end(day: date) -> datetime:
    """Return 23:59:59.999999 in Europe/Paris for the given calendar date."""
    return datetime.combine(day, time.max, tzinfo=APP_TZ)

log info "~*~*~*~ YTMtoMaloja (fetch) ~*~*~*~"

if ! command -v uv >/dev/null 2>&1; then
  log error "uv is required for 'fetch' but was not found on PATH. Install it from https://docs.astral.sh/uv/getting-started/installation/, then try again."
  exit 1
fi

cookie=""
if [[ -n "${args[--cookie-file]}" ]]; then
  cookie=$(<"${args[--cookie-file]}") || {
    log error "Could not read cookie file '${args[--cookie-file]}'."
    exit 1
  }
elif [[ -n "${args[--cookie]}" ]]; then
  cookie="${args[--cookie]}"
elif [[ -n "${YTM_COOKIE:-}" ]]; then
  cookie="${YTM_COOKIE}"
fi

if [[ -z "$cookie" ]]; then
  log error "No YT Music cookie provided. Use --cookie, --cookie-file, or the YTM_COOKIE environment variable. See README.md for how to obtain one."
  exit 1
fi

since_epoch=""
if [[ -n "${args[--since]}" ]]; then
  since_epoch=$(TZ=UTC date -d "${args[--since]}" +%s)
fi

limit="${args[--limit]}"

if [[ -n "${args[--timestamp]}" ]]; then
    export_time="${args[--timestamp]}"
else
    export_time=$(date +%s)
fi

outfile="${args[out_dir]}/maloja_export${export_time}.json"

log info "Fetching YT Music history via cookie authentication..."

scrobbles_json=$(YTM_FETCH_COOKIE="$cookie" uv run --with ytmusicapi - "$since_epoch" "$limit" <<'PYEOF'
import datetime
import json
import os
import re
import sys

try:
    from ytmusicapi import YTMusic
except ImportError:
    print("ytmusicapi is not installed. Install it with: pip install ytmusicapi", file=sys.stderr)
    sys.exit(1)

since_epoch = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] else None
limit = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else None
since_epoch = int(since_epoch) if since_epoch else None
limit = int(limit) if limit else None

cookie = os.environ.get("YTM_FETCH_COOKIE")
if not cookie:
    print("No cookie provided", file=sys.stderr)
    sys.exit(1)

# Only the Cookie header is required from the caller; the rest of these are
# fixed values ytmusicapi expects to see in a browser-copied header set.
# "authorization" is a placeholder: ytmusicapi recomputes the real
# SAPISIDHASH value per-request from the SAPISID cookie, it just needs the
# literal substring "SAPISIDHASH" here to recognize this as cookie auth.
headers = {
    "cookie": cookie,
    "x-goog-authuser": "0",
    "x-origin": "https://music.youtube.com",
    "authorization": "SAPISIDHASH",
}

try:
    yt = YTMusic(auth=headers)
except Exception as e:
    print(f"Failed to authenticate with YT Music: {e}", file=sys.stderr)
    sys.exit(1)

try:
    history = yt.get_history()
except Exception as e:
    print(f"Failed to fetch YT Music history: {e}", file=sys.stderr)
    sys.exit(1)

today = datetime.date.today()


monday_this_week = today - datetime.timedelta(days=today.weekday())
first_of_this_month = today.replace(day=1)


def resolve_date(label):
    if not label:
        return None
    normalized = label.strip().lower()

    if normalized == "today":
        return today
    if normalized == "yesterday":
        return today - datetime.timedelta(days=1)

    # YT Music only gives day-level buckets for the last couple of days;
    # anything older is grouped into much coarser week/month buckets. These
    # anchors are a best-effort placeholder for "somewhere in that window",
    # not a real date.
    if normalized == "this week":
        return monday_this_week
    if normalized == "last week":
        return monday_this_week - datetime.timedelta(days=7)
    if normalized == "this month":
        return first_of_this_month
    if normalized == "last month":
        last_month_year = first_of_this_month.year - (1 if first_of_this_month.month == 1 else 0)
        last_month_month = 12 if first_of_this_month.month == 1 else first_of_this_month.month - 1
        return datetime.date(last_month_year, last_month_month, 1)

    relative = re.match(r"^(\d+)\s+(day|week|month|year)s?\s+ago$", normalized)
    if relative:
        amount = int(relative.group(1))
        unit = relative.group(2)
        if unit == "day":
            return today - datetime.timedelta(days=amount)
        if unit == "week":
            return today - datetime.timedelta(weeks=amount)
        if unit == "month":
            return today - datetime.timedelta(days=30 * amount)
        if unit == "year":
            return today - datetime.timedelta(days=365 * amount)

    for fmt in ("%b %d, %Y", "%b %d", "%B %d, %Y", "%B %d", "%Y-%m-%d"):
        try:
            parsed = datetime.datetime.strptime(label.strip(), fmt)
            if "%Y" not in fmt:
                parsed = parsed.replace(year=today.year)
            return parsed.date()
        except ValueError:
            continue

    return None


# YT Music's history endpoint never gives a real timestamp: only "Today" and
# "Yesterday" are day-level, everything older is bucketed into much coarser
# windows ("This week", "Last week", "This month", ...). Every scrobble below
# is stamped at noon UTC on a best-effort anchor date for its bucket --
# plays within the same bucket are not distinguishable from one another, and
# the further back a bucket goes the less its anchor date means.
scrobbles = []
skipped_unparsed = 0
skipped_before_since = 0
oldest_seen_epoch = None

# Resolve every entry up front (regardless of --since/--limit) so we can tell
# whether the API's response window reached back as far as --since asked for,
# as opposed to --since legitimately excluding nothing.
resolved_entries = []
date_counts = {}
for song in history:
    played_label = song.get("played")
    resolved = resolve_date(played_label)
    if resolved is None:
        skipped_unparsed += 1
        print(
            f"warning: could not resolve play date from label {played_label!r} "
            f"for '{song.get('title')}', skipping",
            file=sys.stderr,
        )
        continue
    resolved_entries.append((song, resolved))
    date_counts[resolved] = date_counts.get(resolved, 0) + 1

# Many entries share the same resolved bucket date. Stamping all of them at
# one fixed instant (e.g. noon) would make them collide with each other, and
# with anything a scrobbler already recorded for that day, at the database
# level (Maloja only de-duplicates timestamps within a single import, not
# against what's already stored). Spreading same-day entries evenly across
# the whole day instead keeps them distinct and cuts collision odds with
# real pre-existing history -- it's still a placeholder position within the
# day, not a real play time.
date_indices = {}
resolved_songs = []
for song, resolved in resolved_entries:
    count = date_counts[resolved]
    index = date_indices.get(resolved, 0)
    date_indices[resolved] = index + 1

    day_start = datetime.datetime.combine(resolved, datetime.time(hour=0), tzinfo=datetime.timezone.utc)
    spacing = 86400 // count
    play_dt = day_start + datetime.timedelta(seconds=index * spacing)
    play_epoch = int(play_dt.timestamp())

    resolved_songs.append((song, play_epoch))
    if oldest_seen_epoch is None or play_epoch < oldest_seen_epoch:
        oldest_seen_epoch = play_epoch

for song, play_epoch in resolved_songs:
    if since_epoch is not None and play_epoch < since_epoch:
        skipped_before_since += 1
        continue

    artists = [a.get("name") for a in (song.get("artists") or []) if a.get("name")]
    album = song.get("album")
    album_name = album.get("name") if isinstance(album, dict) else None
    # Maloja's native import format expects track.album as either null or an
    # object with "albumtitle"/"artists" keys -- a bare string breaks its
    # parser (it calls .get() on this value).
    album_field = {"albumtitle": album_name, "artists": None} if album_name else None

    scrobbles.append(
        {
            "time": play_epoch,
            "track": {
                "artists": artists,
                "title": song.get("title"),
                "album": album_field,
                "length": song.get("duration_seconds"),
            },
            "duration": None,
            "origin": "client:YTM",
        }
    )

    if limit is not None and len(scrobbles) >= limit:
        break

print(
    f"info: resolved {len(scrobbles)} scrobble(s); skipped {skipped_unparsed} with "
    f"unparseable dates, {skipped_before_since} before --since cutoff",
    file=sys.stderr,
)

if since_epoch is not None and oldest_seen_epoch is not None and oldest_seen_epoch > since_epoch:
    since_date = datetime.datetime.fromtimestamp(since_epoch, tz=datetime.timezone.utc).date()
    oldest_date = datetime.datetime.fromtimestamp(oldest_seen_epoch, tz=datetime.timezone.utc).date()
    print(
        f"warning: --since asked for entries back to {since_date}, but the oldest entry YT "
        f"Music returned was from around {oldest_date}. This API only exposes a limited "
        "recent window (no pagination), so anything older than that could not be checked "
        "and may be missing from this result -- it was not necessarily excluded by --since.",
        file=sys.stderr,
    )

print(json.dumps(scrobbles))
PYEOF
) || {
  log error "Fetching YT Music history failed."
  exit 1
}

scrobble_count=$(echo "$scrobbles_json" | jq 'length')

export_json=$(echo "$scrobbles_json" | \
jq --arg export_time "$export_time" -aM \
'{ "maloja": {"export_time": $export_time},
"scrobbles": [.[]] }')

if [[ -n "${args[--dry-run]}" ]]; then
  log info "Dry run: found ${scrobble_count} scrobble(s). Nothing was written to ${outfile}."
  echo "$export_json"
else
  echo "$export_json" > "$outfile"
  log info "Wrote ${scrobble_count} scrobble(s) to ${outfile}"
fi

log info "~*~*~*~ fin ~*~*~*~"

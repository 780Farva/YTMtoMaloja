# YTMtoMaloja

A little project to get YouTube Music listening history into a JSON format compatible with Maloja data exports, either from a Google Takeout dump or by pulling recent history directly from YT Music.

# Installation
This is a bash project so just clone the repo, or download just the `ytmaloja` file and place it somewhere you can reach it from your terminal.

## Dependencies
- [jq](https://github.com/bobbyiliev/introduction-to-bash-scripting/blob/main/ebook/en/content/018-working-with-json-in-bash-using-jq.md) -- required for both commands below.
- [`uv`](https://docs.astral.sh/uv/getting-started/installation/) -- only required for `ytmaloja fetch`. It transparently manages a Python interpreter and installs [`ytmusicapi`](https://pypi.org/project/ytmusicapi/) on first run, so there's nothing else to set up. `ytmaloja convert` needs nothing beyond `jq`.

# Usage

There are two ways to get your listening history out: converting a Google Takeout export, or fetching recent history directly from YT Music with a browser cookie.

Both commands support `--dry-run`, which runs the whole process and reports what would have been written, without creating or modifying any file.

## `ytmaloja convert` -- from a Google Takeout export

```bash
ytmaloja convert ./watch-history.json
# or, for backwards compatibility with older versions of this tool, "convert" can be omitted:
ytmaloja ./watch-history.json
```

### Getting Your watch-history.json from Google
1. Go to Google Takeout

    Open [Google Takeout](https://takeout.google.com/settings/takeout).


2. Deselect all services

    Deselect all the services that you don't want to download. You can leave only YouTube and YouTube Music selected.
    <p style="text-align: center;">
    <img src=./docs/step2.gif>
    </p>

3. Select YouTube content option

    Select "YouTube" as the content option.
    <p style="text-align: center;">
    <img src=./docs/step3.gif>
    </p>

4. Choose export format

    Click the button that says "Multiple Formats" to open up a dialog where you can select formats for different data. Scroll to find "history" and choose "JSON" as the export format (the default is HTML). This will ensure that your watch history is exported in JSON format, which is required by this program.

    >**Bonus:** If you want to minimize the time it takes to do all this, also click the button that says "All YouTube data included", click "Deselect all" in the dialog that pops up, and only select "history".

    <p style="text-align: center;">
    <img src=./docs/step4.gif>
    </p>

5. Create export

    Click on "Next step", review the options given to you and finally click the "Create export" button to start the process. You will be emailed a link with a zip file that contains your YouTube watch history if thats what you chose. Otherwise wait for your file to become available in whichever mode you selected.

    <p style="text-align: center;">
    <img src=./docs/step5.gif>
    </p>

6. Unzip the file

    Unzip the zip file and find the watch-history.json file inside. This file contains your YouTube watch history in JSON format! Make note of where you've saved it to.

### Input Example

```json
[{
  "header": "YouTube Music",
  "title": "Watched You Got One Too",
  "titleUrl": "https://music.youtube.com/watch?v\u003d4hvGypikiXo",
  "subtitles": [{
    "name": "Idle Garden - Topic",
    "url": "https://www.youtube.com/channel/UCuwGBVfSeLIwtAdCqUPKDjw"
  }],
  "time": "2025-04-28T12:23:47.000Z",
  "products": ["YouTube"],
  "activityControls": ["YouTube watch history"]
},

... more entres ...
some might look like this, and we want to filter them out since theyre not YouTube Music
{
  "header": "YouTube",
  "title": "Watched Old School Tech is better than LCD?! #gadgets #review #aliexpress #lcd #display",
  "titleUrl": "https://www.youtube.com/watch?v\u003dJ0md-P3Zq7g",
  "subtitles": [{
    "name": "GreatScott!",
    "url": "https://www.youtube.com/channel/UC6mIxFTvXkWQVEHPsEdflzQ"
  }],
  "time": "2025-03-04T16:15:58.427Z",
  "products": ["YouTube"],
  "activityControls": ["YouTube watch history"]
}.

... followed by about a bajillion more entries
]
```


### Output Example

```json
{
   "maloja": {
      "export_time": 1745800818
   },
   "scrobbles": [
      {
         "time": 1745799827,
         "track": {
            "artists": [
               "Idle Garden"
            ],
            "title": "You Got One Too",
            "album": null,
            "length": null
         },
         "duration": null,
         "origin": "client:YTMtoMaloja"
      },
      ... other entires ...
   ]
}
```

## `ytmaloja fetch` -- directly from YT Music, no Takeout required

```bash
ytmaloja fetch --cookie-file ./ytm_cookie.txt
```

:::warning

Communication with YT Music this way is **unofficial**, not supported or endorsed by Google, and may stop working at any time if Google changes how YT Music works. Cookie-based sessions can also be invalidated by Google unpredictably. This is the same tradeoff other unofficial scrobblers (e.g. [multi-scrobbler](https://github.com/foxxmd/multi-scrobbler)) make to support YT Music at all.

:::

### Important limitations

YT Music's history endpoint is not a real historical API, so `fetch` cannot do what a Takeout export can:

- **There is no true date-range query.** `fetch` only ever sees whatever recent history YT Music's history page currently shows in a single request -- typically the last couple hundred plays, not months of history. `--since` only filters *within* that window; it can't reach further back than YT Music itself exposes. If you ask for `--since` a date older than anything actually returned, `fetch` prints a warning telling you so (rather than silently reporting "0 excluded" and letting you assume the gap was covered) -- it's a sign you need a Takeout export to fill that range, not `fetch`.
- **There is no exact play time, and precision degrades fast the further back you go.** YT Music only gives real day-level labels for `Today`/`Yesterday`; everything older is bucketed into much coarser windows like `This week`, `Last week`, or `This month`. `fetch` resolves each bucket to a best-effort anchor date (e.g. the Monday of "this week") and spreads same-day entries evenly across that day so they get distinct timestamps -- but the further back a bucket goes, the less that anchor date (and the spread-out times within it) actually reflect when you really listened.
- Timestamps are placeholders, not history. Because of the above, don't treat `fetch`'s output as a reliable historical record to dedupe against later -- if you re-import an overlapping period, Maloja won't reliably recognize the overlap (its own duplicate protection is only exact-timestamp matching within one import), so trim overlapping ranges yourself before importing twice.
- If a play's bucket label can't be resolved for any reason, that entry is skipped (with a warning printed to stderr) rather than guessed at.

If you want a complete, accurate history, use `ytmaloja convert` with a Google Takeout export. Use `fetch` to top up recent listening without waiting on a new Takeout export, and run it with `--dry-run` first to see what it would produce.

### Getting your YT Music cookie

`fetch` needs the raw `Cookie` request header from a browser session logged into music.youtube.com (it specifically needs the `__Secure-3PAPISID` value that's part of it):

1. Open a new browser tab and log into [music.youtube.com](https://music.youtube.com).
2. Open developer tools (`Ctrl-Shift-I`, or `Cmd-Option-I` on macOS) and go to the **Network** tab.
3. Filter requests by `browse`, then click on a request going to `music.youtube.com/youtubei/v1/browse` (you may need to click around the site, e.g. open the Library page, to trigger one).
4. In the request's **Headers**, find `Cookie` and copy its full value.
5. Save it to a file (e.g. `ytm_cookie.txt`) and pass it with `--cookie-file`, or export it as `YTM_COOKIE`.

It's recommended to do this from an Incognito/Private window and close it immediately after, to reduce the chance the session gets invalidated by normal browsing. If `fetch` starts failing with an authentication error later on, just repeat these steps to get a fresh cookie.

Prefer `--cookie-file` or the `YTM_COOKIE` environment variable over `--cookie` directly -- passing a secret as a CLI flag can leak it into your shell history and to other users on the same machine via `ps`.

### Options

```bash
ytmaloja fetch [OUT_DIR] [--since DATE] [--limit N] [--dry-run] [--timestamp UNIX_TIME]
```

- `--since` -- only keep entries on or after this date (anything GNU `date -d` accepts, e.g. `2025-01-01`, `'3 days ago'`). See limitations above.
- `--limit` -- only keep the N most recent entries.
- `--dry-run` -- run the whole fetch and print what would be written, without touching disk.


# Future Work

You may have noticed that at the moment this project leaves the album field empty when converting a Takeout export.
Using an API like Musicbrainz or AudioDB is left as future work. (`fetch` already fills in `album`/`length` when YT Music's API provides them.)

# Developing

This project uses [Bashly](https://github.com/DannyBen/bashly)!
If you'd like to pull it and modify it, understanding how to work within bashly projects is the place to start.
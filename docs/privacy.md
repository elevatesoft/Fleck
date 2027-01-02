# Privacy

Fleck keeps your notes on your Mac and needs no account. This page lists what
is stored, what uses the network, and exactly what the anonymous usage reports
contain. It describes Fleck 2.1.0.

## What stays on your Mac

- **Notes.** Readable Markdown files, with optional RTF sidecars and JSON
  settings, in `~/Library/Application Support/Fleck`.
- **Your voice.** Speech is turned into text on your Mac. Fleck doesn't keep a
  recording once it's text. A recording that doesn't get transcribed is saved on your Mac, even if you quit Fleck or have history turned off. It stays until Fleck transcribes it or you delete it in Dictation History.
- **Dictation history.** The text and where it went, for 30 days.

Fleck doesn't encrypt your notes. Software already running as your macOS user
can read what you can read. Agent credentials are kept in separate,
owner-only files on this Mac, not in note files or preferences.

## What uses the network

| Feature | When | What it contacts |
| --- | --- | --- |
| Anonymous usage reports | Usage reports are on by default. If you turned them off in Fleck 1.15, they stay off. A choice from an older version may not carry over, so check Settings → General → Privacy. | PostHog in the US |
| Voice, filing and wording models | When you download the voice model. The filing and wording models come with it. | Hugging Face |
| Updates | When you choose **Check for Updates…**. Fleck doesn't check on a schedule, and downloads only after you choose **Install Update**. | GitHub |
| Agent event callbacks | Only if you approve a subscription | The HTTPS endpoint you approved |

Each of these services sees ordinary connection information, such as your IP
address.

The Agent Connector handles note requests over a private socket on your Mac.
The AI app you connect is separate software: if it uses an online model, the
notes you let it read can be sent to that provider under its own terms.

## Anonymous usage reports

Usage reports are on by default. If you turned them off in Fleck 1.15, they stay off. A choice from an older version may not carry over, so check Settings → General → Privacy.

Reports are used only to improve Fleck. A first-use notice in the Notes window links to Settings.

**To turn them off:** open **Settings → General → Privacy** and switch off
**Share anonymous usage reports**. Anything not sent yet is dropped. Reports
already sent stay sent.

### What Fleck sends

- Counts of features used, such as notes created, searches run or Settings
  opened, and of a few signs of trouble, such as a repeated search.
- Rough ranges for how long each stretch of use lasted, how long launch, search
  and saving took, and how long any freeze lasted.
- Whether saves succeeded or failed.
- One count per active day with a rough install age, and one per day you edit a
  note.
- For a new install, one count, plus whether a note was edited on the first day
  and again on a later day in the first week.
- The Fleck version, macOS major version and UTC date.

### What Fleck never sends

- Your notes, search text, file names or file paths.
- Recordings, transcripts, or how many dictations you made or how they went.
- An ID for you or your Mac. Each report gets a new random ID.

PostHog receives your IP address when Fleck connects. Fleck asks it not to look
up a location or create a person profile. Fleck keeps a few markers on your
Mac, such as the last day it reported, so it doesn't count a day twice.

A source build sends nothing unless it is packaged with a reporting token.

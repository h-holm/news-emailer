# news-emailer

[![CI](https://github.com/h-holm/news-emailer/actions/workflows/ci.yml/badge.svg)](https://github.com/h-holm/news-emailer/actions/workflows/ci.yml)

A Bash script that emails the latest news files, such as EPUBs for an e-reader, to a
reader with [Mutt](http://www.mutt.org), one email per publication. It was written to run
from cron on a Raspberry Pi after
[raspberry-pi-news-fetcher](https://github.com/h-holm/raspberry-pi-news-fetcher) has
fetched the news, and to send it to Kindles through their Send to Kindle addresses.

## How it works

For each source in a sources file, the script looks in a news folder, subfolders
included, for files that changed in the last 3 days (`--max-num-days`) and whose name
contains the source's name, and emails the newest one:

- the subject is today's date and the source, e.g. `2024-01-06 Le Monde`;
- the body comes from a text file;
- the file is attached. One email per file keeps each email under the mail provider's
  size limit.

A source without a recent file is reported and skipped. A failed send is reported, and
the run goes on with the next source. The exit status says how it went (see "Usage").

## Files

| Path | What it is |
|---|---|
| `send_news_over_email.sh` | The script. |
| `examples/` | An example sources file and email body. |
| `tests/test.sh` | Tests, with a stand-in `mutt` that sends nothing. |
| `local/`, `logs/` | Your sources files, email body and logs. Git ignores both. |

## Requirements

- Linux, with bash 5.1 or later, `getopt` from util-linux, and GNU findutils and
  coreutils: what Debian, Ubuntu and Raspberry Pi OS ship. The script doesn't run on
  macOS (bash 3.2 and a BSD `getopt`), and says so.
- [Mutt](http://www.mutt.org), set up to send mail (see "Setup").
- An email account that can send over SMTP. With Gmail: 2-Step Verification turned on
  and an [app password](https://support.google.com/accounts/answer/185833).
- Used on a Raspberry Pi with Raspberry Pi OS (Debian 13 "trixie", 64-bit), bash
  5.2.37, util-linux 2.41.5 and Mutt 2.2.13. CI runs the tests on bash 5.1, 5.2 and 5.3.

## Setup

1. **Mutt:** `sudo apt-get install mutt`
2. **The script:** `git clone https://github.com/h-holm/news-emailer.git`
3. **Mutt's settings**, in `~/.muttrc`. This is enough to send with Gmail:

   ```muttrc
   # "you" is your Gmail address without @gmail.com.
   set from = "you@gmail.com"
   set realname = "News"
   set smtp_url = "smtp://you@smtp.gmail.com:587/"
   set smtp_pass = "the app password"
   # Gmail keeps a copy of what it sends. Without this, Mutt keeps one more copy of every
   # email, attachment included.
   set copy = no
   ```

   The file holds a password: make it readable only by you, with
   `chmod 600 ~/.muttrc`. Use an app password, not the account's password, so that you
   can revoke it on its own.
4. **Your sources and email body**, in `local/`:

   ```shell
   cd news-emailer
   mkdir -p local logs
   cp examples/sources.txt local/reader.sources
   cp examples/email-body.txt local/email-body.txt
   ```

   Then edit both. The sources file lists one source per line; blank lines and lines
   that start with `#` are ignored. Use one sources file per reader if readers want
   different news.
5. **Kindle** (optional): the recipient is the Kindle's Send to Kindle address. Find it on
   Amazon under *Manage Your Content and Devices*, *Preferences*, *Personal Document
   Settings*, and add the sending address to the *Approved Personal Document E-mail List*
   there. Amazon doesn't deliver email from addresses that aren't on the list.
6. **Test**, with your own address as the recipient:

   ```shell
   ./send_news_over_email.sh --recipient you@example.com \
     --sources-file local/reader.sources --body-file local/email-body.txt \
     --from-dir /path/to/news
   ```
7. **Schedule** it with cron (below).

## Usage

```text
send_news_over_email.sh -r ADDRESS -s FILE -b FILE -f DIR [-m DAYS] [--max-size-mb MB]

  -r, --recipient ADDRESS    Email address to send to.
  -s, --sources-file FILE    News sources, one per line.
  -b, --body-file FILE       Text file with the body of every email.
  -f, --from-dir DIR         Folder with the news files (subfolders are searched too).
  -m, --max-num-days DAYS    Only send files changed in the last DAYS days. Default: 3.
      --max-size-mb MB       Skip files larger than MB megabytes instead of sending them.
                             Default: 0, no limit.
  -h, --help                 Show the help and exit.
```

A run prints one line per source and a summary, along with Mutt's own messages:

```text
-------------------------------------------------------------
2024-01-06 07:30:01 send_news_over_email.sh: 3 source(s), files from the last 3 day(s) in /home/reader/news
The Economist: sending The Economist-2024-01-05-1500.epub (12.4 MB)
Le Monde: no file from the last 3 day(s)
Zeit Online: sending Zeit Online-2024-01-05-1500.epub (0.6 MB)
2024-01-06 07:30:14 send_news_over_email.sh: done: 2 sent, 1 without a file (Le Monde).
```

| Exit status | Meaning |
|---|---|
| 0 | Every file found was sent. Sources without a recent file don't count as failures. |
| 1 | At least one send failed, or a file was skipped as too large. The others were sent. |
| 2 | Wrong usage or a missing requirement. Nothing was sent. |

## Scheduling with cron

One line per reader, in `crontab -e`. This one sends on Saturdays at 07:30:

```crontab
# m  h  dom mon dow  command
30 7 * * 6  cd "$HOME/news-emailer" && ./send_news_over_email.sh --recipient reader@example.com --sources-file local/reader.sources --body-file local/email-body.txt --from-dir "$HOME/news" >> logs/reader.log 2>&1
```

- Schedule it after the news has been fetched. With several readers, a few minutes
  apart is kind to the mail server.
- `logs/` grows by a few lines per run. Rotate it with `logrotate` if you like.

## When a send fails

The log says which source failed, and Mutt's message above it says why.

- **"552 5.3.4 … MaxSizeError"** (Gmail) or another size error: the file is larger than
  the provider allows. Attachments grow by about a third when they're encoded, so Gmail's
  25 MB limit means about 18 MB of file. Add `--max-size-mb 18` to skip such files with
  a clear line in the log instead of uploading them first.
- **"SMTP session failed"** with an authentication error: check `smtp_url` and the app
  password in `~/.muttrc`. Send a test mail by hand to see Mutt's whole message:
  `echo test | mutt -s test -- you@example.com`
- **"Fcc to … failed"**: Mutt couldn't save its copy of the email; the email itself was
  sent. `set copy = no` in `~/.muttrc` turns the copy off.
- **"no file from the last 3 day(s)"**: nothing in the news folder has the source's
  name in its file name and changed recently. Check the spelling against the file names,
  and that the news was fetched.

## Development

- The script is Bash 5.1 or later and uses no other language.
- After a change, run `shellcheck send_news_over_email.sh tests/test.sh` and
  `bash tests/test.sh`. They need Linux; on a Mac, run the tests in a container:
  `docker run --rm -v "$PWD:/w:ro" debian:trixie-slim bash /w/tests/test.sh`
- The tests never send email: a stand-in `mutt` goes first in `PATH` and records what it
  would send. The one test that needs Mutt to be missing is skipped where a real one is
  installed.
- Addresses, readers' source lists and email bodies stay out of the repository: in
  `local/`, which git ignores, or in the crontab.
- CI (`.github/workflows/ci.yml`) runs shellcheck, then the tests on bash 5.1 (Ubuntu
  22.04), 5.2 (Debian 13) and 5.3 (Ubuntu 26.04).

## License

MIT; see `LICENSE`.

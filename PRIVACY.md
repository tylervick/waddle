# Waddle Privacy Policy

Waddle collects nothing on its own. The one thing it can send to its
developer is a crash report, and only when you choose to send one. A crash
report is anonymous: the app asks for no name, has nowhere to type
anything, and sends nothing that says who you are. On the App Store, Waddle's privacy label lists it as Crash
Data, not linked to you.

- The app connects to the network for two things, each only when you ask:
  to send a crash report when you tap Send (described below), and to
  download a file. A download is
  a link you give it (Add → From a Link…, or a link you drop on the
  library), or Freedoom, when you tap Get on the Get Freedoom tile. That
  tile is on the shelf only while your library lacks one of the two
  Freedoom games, shows the
  download's size before you tap, and downloads one file from github.com:
  the Freedoom 0.13.0 release
  (`https://github.com/freedoom/freedoom/releases/download/v0.13.0/freedoom-0.13.0.zip`),
  which the app checks against a fingerprint it ships with. Showing the
  tile makes no connection. Only that link's server (and any server it
  redirects to) sees the request. GitHub answers the Get Freedoom request with a
  redirect to its own download server, `release-assets.githubusercontent.com`,
  which then receives the same request. Each server sees your IP
  address, as any server you connect to does, and the request's headers, which are
  fixed and say nothing about you or your device: `User-Agent: Waddle`
  (no version numbers), `Accept-Language: *` (no language preference),
  `Accept: */*`, `Accept-Encoding: gzip, deflate, br`,
  `Cache-Control: no-cache`, and the server's own name. No cookies,
  account or identifiers are sent or stored, nothing is cached, and the
  app keeps no history of the links. The Get Freedoom download sends the
  same request, with the same headers, and nothing else.
  The app makes no network connections on its own. Beyond that
  download, the only data this app ever sends anywhere is what you choose
  to send from the About screen or from the crash report sheet described
  below. The
  diagnostics file you export or attach to a feedback email goes only where
  you send it, when you send it. The app version, iOS version and device
  model reach GitHub when you tap Open GitHub to start a bug report, and
  become a public issue only if you submit it there.
- **Crash reports.** If Waddle closes unexpectedly, iOS saves a report of
  what the app was doing, and the next time you open Waddle it may ask
  whether you want to send it. The sheet shows the whole report before you
  decide. If you tap Send, the app sends that report, and nothing else, to a
  small service the developer runs, at
  `https://crash.waddle.page/v1/crash-report`. The sheet asks for no name
  and no note, and has nothing to type in; where the service expects a name
  every report carries the same fixed word, "anonymous", and where it
  expects a note every report leaves it empty. The report holds:
  the app version and build number; the iOS version; the device model; the
  kind of crash (the exception type and code, the signal, the start of iOS's
  termination reason and, for an Objective-C exception, the name of its
  class, without its message); the start and end of the period iOS's report
  covers, which in effect says when the crash happened; and the crashed
  thread's list of positions in code, each one the name of the app or
  system library it is in, that library's build identifier (the same for
  everyone running that build), and a number. It holds no file names, no
  game names and no identifier of you or your device. The service, which Cloudflare hosts, saves the report, with the
  time it arrived, as one entry in a private GitHub repository that only
  the developer can read, and uses it only to find and fix crashes. It
  keeps each report for 30 days and then deletes it by itself, usually
  within an hour or so and within a few hours when many reports arrived on
  the same day. As with any connection, the service sees your IP address: it
  uses the address for about a minute, to limit how many reports one
  connection can send, and never saves it, with your report or anywhere
  else. It keeps no log of requests. Nothing is sent if you tap Not Now, nothing is sent in
  the background, and a report that fails to send is sent again only if you
  tap Send again. You can turn the question off under About, Diagnostics.
- There are no analytics services, no tracking, and no third-party SDKs
  that phone home. The app keeps simple usage counts on your device, which
  leave it only inside a diagnostics file you choose to send.
- WAD files you import, from Files or from a link, and a Freedoom you
  download, stay on your device.
  They are never uploaded or shared anywhere.

The App Store itself may collect standard install and crash metrics; those
are governed by [Apple's privacy policies](https://www.apple.com/legal/privacy/),
not ours.

Questions? Open an issue on this repository.

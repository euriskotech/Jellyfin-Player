# Jellyfin Player

A customisable Jellyfin client for iPhone, iPad and Apple TV, built with SwiftUI and the official
[Jellyfin Swift SDK](https://github.com/jellyfin/jellyfin-sdk-swift).

## Status

All four planned steps are in: connect to a server, pick a user (password or Quick Connect), stay signed in, and
browse your library with Continue Watching, Next Up, Recently Added, library grids, collections, show and
episode pages, and search. Playback uses the app's own player (big remote-friendly controls, scrubbing with previews), plays files directly when it can and
asks the server to remux or transcode when it can't, and keeps Jellyfin's resume points and watched status
in sync. Settings > Appearance sets the theme, accent colour and poster size, and Settings > Home Screen
chooses and reorders the home rows (including a Favourites row). All settings are per user on each device.

Collections leave out films from libraries you've hidden on the device or excluded from "My Media" in
Jellyfin, and can also hide anything tagged as 3D.

Plan:

1. ~~App skeleton, server sign-in, user picker, saved login~~
2. ~~Library browsing: Continue Watching, Next Up, Recently Added, Movies, TV, Collections, search
   (collections only show items from libraries you've allowed)~~
3. ~~Playback: direct play with transcode fallback, resume and watched sync, subtitle and audio defaults
   that stick~~
4. ~~Customisation: themes, accent colours, choose and reorder home rows~~

## Getting started

You need a Mac with Xcode 26 or later (that is what CI builds with).

```sh
brew install xcodegen      # once
xcodegen generate          # whenever project.yml changes or files are added
open JellyfinPlayer.xcodeproj
```

Pick the **JellyfinPlayer** scheme for iPhone and iPad, or **JellyfinPlayerTV** for Apple TV.
To run on a real device, put your Team ID in `Config/Secrets.xcconfig` as `DEVELOPMENT_TEAM = ABCDE12345`
(see `Config/App.xcconfig`) and re-run `xcodegen generate`. Picking a team under *Signing & Capabilities*
also works, but is lost the next time the project is generated.

## TestFlight

Both apps share one bundle ID (`com.euriskotech.jellyfinplayer`), so they are one App Store Connect app
with iOS and tvOS builds, and a tester gets both.

1. Create the app once in App Store Connect (*Apps > + > New App*), ticking iOS and tvOS, with bundle ID
   `com.euriskotech.jellyfinplayer` (register it first under *Certificates, IDs & Profiles > Identifiers*
   if it isn't in the list).
2. In Xcode pick the scheme and *Any iOS Device* or *Any tvOS Device*, then *Product > Archive*.
3. In the Organizer, *Distribute App > TestFlight & App Store* (or *TestFlight Internal Only*). Leave
   *Manage version and build number* on, so each upload gets a new build number. Repeat for the other scheme.
4. In App Store Connect > TestFlight, add testers. Internal testers (up to 100) must be users on your team
   (*Users and Access*) and get builds straight away. External testers just need an email or a public link,
   but the first build of each version goes through a short Beta App Review.
5. Testers install the TestFlight app on their iPhone, iPad or Apple TV and accept the invite. Builds expire
   after 90 days.

The `.xcodeproj` is generated from `project.yml` and isn't committed, so there are no project-file merge
conflicts.

## Layout

```
project.yml                 XcodeGen project: iOS and tvOS targets sharing all sources
App/Sources/App             App entry point and top-level navigation
App/Sources/Core            Session state, saved servers/users, Keychain, server address handling
App/Sources/Features        Screens, grouped by feature
App/Resources               Asset catalog
App/Resources-tvOS          Apple TV app icon and Top Shelf images
```

## Notes

- Subtitles: the app picks tracks from your defaults (Settings > Playback) every time something plays, tells
  the server explicitly when subtitles are off, and turns off AVPlayer's automatic track choice so the file's
  "default" flags and the system caption setting can't switch subtitles back on.
- Player on Apple TV: click left/right to skip (lengths in Settings > Player), hold to scan, swipe across the
  touch surface to scrub (slow swipes are precise, fast ones cover minutes), click to play from the preview or
  press Back to return. From the button row, press up to land on the scrub bar and click it to scrub. Swipe down for big Subtitles / Audio / Speed / Chapters / Restart buttons.
- Scrub previews use Jellyfin's trickplay images (enable "Trickplay image extraction" on the library in
  Jellyfin 10.9+). Without them, files that play directly get frames straight from the video instead.
- Picture-based subtitles (PGS, VobSub) are burned in by the server, since AVPlayer can't draw them.
- Streaming services (Netflix, Prime Video, Disney+, Apple TV+, HBO Max, Paramount+): with a free TMDB API key
  (Settings > Customise > Streaming Services, or `TMDB_API_KEY` in a git-ignored `Config/Secrets.xcconfig`),
  film, show and person pages show the logo of each service a title is on (tap to open that app), Movies and
  TV Shows get a switch with Jellyfin plus a logo per service, and Home gets a "Not in Your Library" row per
  service. Availability is JustWatch data via TMDB for the chosen country, and can lag a day. The services have
  no public APIs: title IDs for Netflix, Disney+ and Apple TV come from Wikidata, so those apps open at the
  title when Wikidata knows it. Otherwise iPhone and iPad open the service's search for the title, and Apple TV
  opens the app.
- Trailers: film and show pages get a Trailer button beside Play. A trailer file in the Jellyfin library plays in
  the app's own player. Otherwise it uses the trailer link Jellyfin has, or TMDB's trailer when a TMDB key is set
  (this also covers films owned on Apple and streaming titles). YouTube trailers play inside the app on iPhone and
  iPad, and open in the YouTube app on Apple TV, which can't show web pages.

- Access tokens are stored in the Keychain. Server and user names are stored in UserDefaults.
- Plain `http://` servers on the local network are allowed, since that's how most home servers run.
- Typing just a host name tries `https://host`, then `http://host:8096`, then `http://host`.
- Owned on Apple: Apple doesn't let other apps read iTunes / Apple TV purchases, so the app uses an exported
  list (CSV with `title`, `runtime_min`, `director`, `genre` columns). Import it in Settings > Streaming Services on
  iPhone or iPad, or, for Apple TV, put it at `Config/AppleOwned/AppleOwnedFilms.csv` and run `xcodegen generate`
  before building. That folder is git-ignored so the list never lands in this public repo. Films are matched on
  TMDB by title and running time, get a gold Apple tab in Movies, and play in the Apple TV app.

## Credits

The Jellyfin logo is drawn from [jellyfin-ux](https://github.com/jellyfin/jellyfin-ux), © the Jellyfin contributors,
licensed [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Streaming availability and service logos
come from JustWatch via TMDB. This product uses the TMDB API but is not endorsed or certified by TMDB.

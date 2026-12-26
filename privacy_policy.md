# Privacy Policy

_Last updated: 26 December 2026_

NekoSurf is a free, open-source app for reading 4chan, made by wrngwrld. This policy explains what the app does with your data. In short:

- There's no account, no ads, no analytics and no tracking.
- The app sends nothing to the developer except for the polls on the Boards tab, which you can turn off: a random number made for the app on your phone, and your answer when you vote or write one.
- What you favorite, bookmark, read and save stays on your phone, and in your own iCloud account if you turn on iCloud sync.

## What stays on your phone

NekoSurf keeps these on your phone only:

- Your settings, favorite boards, bookmarks and the filters you set to hide threads and posts
- The threads you've visited (you can turn this off in Settings → History → Track history, or keep them only while the app is open) and, for each thread, the posts you've already seen or not yet, where you left off, what you folded and what you hid (watched posts)
- The text, images and videos of threads you save for offline, in a folder only the app can see, until you remove them
- What you save to the Saved tab, and the lists you put it in: on iPhone in the app's folder, which you can see in the Files app, and on Android in Download/4Chan; or, with Settings → Privacy → Keep saved files in the app turned on, in a folder only the app can see
- When you use Summarize in a thread's menu, search a thread or ask a question about it, on an iPhone with Apple Intelligence: the thread's posts and what you typed are read by Apple's language model on the phone itself, not sent anywhere; a summary is kept only until the app is closed, and searches and answers not at all
- Images and videos you've viewed, cached so they load faster the next time
- Which images and videos you saved to Photos from the app, so the gallery can show they're already there; not backed up or synced
- Which of 4chan's boards are NSFW, from 4chan's board list, so they stay hidden while it loads
- For the polls on the Boards tab: a random number made the first time the app asks for a poll, so a vote counts once and can be changed, and which polls you've hidden
- The version of NekoSurf you chose to skip, if any, so it isn't offered again, and on Android whether you want beta versions
- A backup you make with Settings → Backup → Back up to a file goes where you choose to keep it, such as the Files app
- If you use iCloud sync, a log of what it did lately: when it sent and fetched, how many of each kind of thing (not what they are) and what iCloud answered. It leaves your phone only if you share it from Settings → iCloud sync → Sync log

## What leaves your phone

To work, the app connects to these services. Like any website you visit, they receive your IP address and basic technical details about the request:

- **4chan**, to load boards, threads, images and videos, and to update the threads you saved for offline when the app opens (Settings → Storage → Update saved threads: on Wi-Fi, on Wi-Fi and mobile data, or off). Posting happens only on 4chan's own page, when you reply (see below). 4chan's own policies apply to what it receives.
- **find.4chan.org**, only when you search all of 4chan. It's protected by Cloudflare, so the search runs in a browser view inside the app, which completes Cloudflare's check and keeps its cookie for later searches.
- **Your iCloud account**, on iPhone and iPad with NekoSurf from TestFlight, when you turn on iCloud sync in NekoSurf's Settings: NekoSurf keeps your saved media and its lists, favorite boards, bookmarks, the threads you've visited (unless you keep them only while the app is open) and your watched posts (what you've seen in each, where you left off, what you folded and hid), your thread and post filters and most of your settings in your private iCloud database (CloudKit), so they're the same on your other devices with iCloud sync on. Apple lets the app know by a silent notification when something changed on another device; nothing is shown and no permission is asked for. It goes to your own Apple account, not to the developer, counts toward your iCloud storage, and [Apple's privacy policy](https://www.apple.com/legal/privacy/) applies. It's off until you turn it on. Turning it off in NekoSurf's Settings lets you keep that data in iCloud or delete it; you can also delete it there at any time, or in your iPhone's Settings → your name → iCloud → Storage → NekoSurf.
- **NekoSurf's poll server** (nekosurf-polls, run by the developer on Cloudflare Workers), to show the poll at the top of the Boards tab while one runs, and its pictures. Asking for it sends the app's random number (see above), so the poll can show whether and how you voted; voting sends that number, the poll and your answer. Some polls are a question you answer in your own words: then your answer is the text you write, so leave out anything you don't want the developer to know. The server keeps your answer with that number, to count each phone once and let you change your vote. It keeps nothing else: no name, account, device details or IP address, and no logs of requests. Votes are shown to others only as totals, and what you write is read only by the developer, not shown to other users. Cloudflare runs the server and sees your IP address, like any website you visit; [Cloudflare's privacy policy](https://www.cloudflare.com/privacypolicy/) applies. Turn polls off in Settings → Privacy → Show polls, and the app no longer asks for them.
- **GitHub**, to check whether a newer version of the app is out and, on Android, to download it when you tap Update. These requests carry nothing about you or how you use the app. The download is kept in the app's cache until it's installed or a newer one is out. [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) applies.

Only when you choose them:

- **Reply**, in a post's menu or at the top of a thread, opens 4chan's own page of the thread in a browser view inside the app. What you write, and a file you pick, go from that page to 4chan; the app doesn't read or keep them, and only learns that a reply was posted, to load it in the thread. As in a browser, the page loads 4chan's ads, and its captcha uses Cloudflare and can use hCaptcha; they receive your IP address and can set cookies, which the browser view keeps, as it does 4chan's. Their own policies apply. A link there to another site opens in your browser.
- **Reverse image search** opens Google, Google Lens, Yandex, Bing, SauceNAO, IQDB, TinEye or trace.moe in your browser with the address of the image you picked (for a video, its thumbnail). Searching an archive for the same file opens that archive in your browser with the file's fingerprint (its MD5, which 4chan publishes). Searching the frame a video is showing uploads that frame, a picture, to the service you pick (Google Lens, Yandex, SauceNAO, IQDB or trace.moe); so does searching a file in the Saved tab, which uploads the picture itself (made smaller first if it's large), or for a video the frame it's showing. For Google Lens the app tells Google you declined its optional cookies. That service's privacy policy applies, and a result you tap there opens in your browser.
- **Links** you open go to your browser.
- **Look in archives**, on a thread 4chan has deleted, asks the archives that keep its board whether they have it, all at once: Desuarchive (desuarchive.org), b4k (arch.b4k.dev), Palanq (archive.palanq.win), Archive of Sins (archiveofsins.com), TheBArchive (thebarchive.com), 4plebs (archive.4plebs.org), warosu (warosu.org) and, last, archived.moe. They're run by others, not by 4chan or the developer. They receive the board and the thread's number, and the thread's images and videos then load from the archive's image server. archived.moe is protected by Cloudflare, so it's asked in a browser view inside the app, which completes Cloudflare's check and keeps its cookie for later, as for find.4chan.org. While looking, at most once a week, the app also asks them which boards they keep. Each can be turned off in Settings → Archives, and one that's off is never contacted. Their own policies apply.

## Permissions

- **On iPhone**, the app asks to add to your photo library when you first save something to Photos. It can only add; it can't see your photos.
- **On Android**, the app asks for storage access to keep the Saved tab's files in Download/4Chan (not if you keep them out of Download). On Android 11 and newer, that's Android's access to all files; the app uses it only for that folder. On Android 9 and older, it also asks for storage access to save to your gallery. If you choose a download folder for Save to Photos (Settings → Media → Download folder), Android's folder picker lets the app into that folder only, to save there, until you choose another or go back to Pictures and Movies.
- To update saved threads only on Wi-Fi, the app checks whether the phone is on Wi-Fi or mobile data, without seeing which network. It also notices when the phone connects, to load the pictures and videos that couldn't without a connection. On Android that's the network state permission, which isn't asked for.
- **On Android**, to install an update you downloaded in the app, Android asks you the first time to allow NekoSurf to install apps. It's used for NekoSurf's own updates only, and Android asks you to confirm each one.
- **On iPhone**, if you choose to take a photo or video for a reply on 4chan's page, iOS asks to let the app use the camera, and the microphone for a video's sound. The app uses them for nothing else.
- The app doesn't use your contacts or location, nor, on Android, your camera or microphone.

## How you got the app

- **TestFlight:** Apple runs TestFlight and may share crash reports, usage numbers such as installs and sessions, and any feedback you send through TestFlight with the developer. [Apple's privacy policy](https://www.apple.com/legal/privacy/) applies.
- **GitHub, AltStore, SideStore and similar:** the app and its source listing are downloaded from GitHub. [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) applies.

## Deleting your data

- In **Settings → Storage**, clear the cache of images and videos, and remove threads saved for offline (also in Bookmarks → More → Saved for offline, or from the thread's menu).
- On the **History** page, clear the threads you've visited. Watched posts are forgotten a week after you last opened the thread, unless you've bookmarked it or saved it for offline: then they stay until you remove the bookmark or the saved thread.
- In the **Saved tab**, delete what you've saved.
- **Votes** in a poll, and answers you write to a question, stay on the poll server under the app's random number, which isn't linked to you. You can change them until the poll ends. Uninstalling the app forgets the number, so they can't be changed after that, and they're still kept.
- **Uninstalling** the app deletes everything it stored, except what you saved to Photos, your gallery or your download folder, on Android the Download/4Chan folder (if you kept saved files there), any backup files you kept, and what iCloud sync keeps in your iCloud account (delete it in NekoSurf's Settings or your iPhone's iCloud settings).

## Children

NekoSurf shows 4chan, which is for adults. The app isn't meant for anyone under 18.

## Changes

When this policy changes, the new version is published here with a new date at the top. Earlier versions are in the [repository's history](https://github.com/NekoSurf/NekoSurf/commits/main/privacy_policy.md).

## Contact

Questions about this policy: [Marvin.Jaeckisch1@web.de](mailto:Marvin.Jaeckisch1@web.de), or [open an issue](https://github.com/NekoSurf/NekoSurf/issues).

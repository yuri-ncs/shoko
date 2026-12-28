# WebDAV backup and sync

Open **Profile → Backup and restore → WebDAV backup and sync**. Create a writable folder on an HTTPS WebDAV server and enter its folder URL, username, and password. Use the same folder and encryption passphrase on each device. Shoko stores the connection in Android secure storage. Keep a copy of your passphrase to restore on another device.

- **Upload encrypted backup** saves a snapshot of your library, reading progress, bookmarks, glossaries, and installed script sources. It replaces the previous snapshot in that folder after confirmation. Imported text and comic pages are included. Settings and chapters downloaded from online sources stay on the device. Older backups may require you to import the original file again. Comic pages use Base64 encoding and can exceed the 64 MiB limit.
- **Restore encrypted backup** merges the snapshot into the local library after confirmation. It can restore installed script sources. Review restored sources in **Profile → Sources**.
- **Sync reading progress** exchanges progress for chapters already in each device's library. Shoko matches works by source and identifier, and chapters by their URL, so chapter numbers can differ across devices. A sync keeps the furthest progress for each chapter and preserves skipped chapters. If you reset progress locally, a later sync can bring back the saved progress from the server.

Shoko uses two files in the chosen folder, `shoko-backup-v1.enc` and `shoko-progress-v1.enc`. Both are encrypted on-device with AES-256-GCM and a key derived from your passphrase by PBKDF2-HMAC-SHA-256. The encrypted files are limited to 64 MiB each. The WebDAV server should support HTTPS, HTTP Basic authentication if required, and conditional `PUT` requests with strong ETags. If another device writes the file during an operation, the server can reject the update so you can try again. [HTTP conditional requests](https://httpwg.org/specs/rfc9110.html#conditional.requests)

**Forget connection on this device** removes the credentials and encryption passphrase from this device. The remote files stay in the WebDAV folder.

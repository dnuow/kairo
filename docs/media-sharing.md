# Media Sharing

Open **Main menu → Media Sharing**. Choose **Send media** to pick a file, then add more files before starting. **Send folder** includes media in subfolders (up to 1,000 files). In the Library, right-click a local file, folder or collection and choose **Share file**, **Share folder** or **Share collection**. The sender can review the files and total size before connecting. Click a file to exclude it or include it again. Only the checked files are offered. Files added to a folder later stay private.

**Start sharing** opens a private Iroh connection. **Copy invite** copies a KS1 code. Anyone with this code can save the selected originals, including embedded metadata. Keep it private. A direct connection can reveal your IP address to the other peer. Leave KAIRO running until the recipient finishes. **Stop sharing** ends access. It cannot recall bytes already delivered.

Choose **Receive media**, paste the code and review names and sizes. Choose the folder, then select individual files or **Accept all**. Choose **Decline** to disconnect without downloading. Existing files are preserved by adding a number to new copies. The destination is a flat folder. Up to three downloads run together. **Transfers** shows progress, rate and estimated time. Select an entry to pause, resume, cancel or reveal a saved file.

Both peers check the filename and container header. The receiver checks the first block before allowing playback, even when seeking. These checks can reject unusual or mislabeled files and cannot guarantee a file is harmless. Each 1 MiB block is checked against its SHA-256 digest from the sender before use. This detects transfer errors. Only accept media from trusted senders.

## Interrupted transfers

KAIRO reconnects automatically during a short interruption. Without contact, the receiver closes a standalone session after 90 seconds during an active save or 25 seconds otherwise. The sender can also end access immediately. Completed files stay in the selected folder.

With updated standalone peers, closing KAIRO or disconnecting keeps whole blocks in a temporary `.kairo-*.part` file. To continue, rejoin the sender, choose the same download folder, then select **Resume** or accept the selection again. A new invite works too. KAIRO keeps a local index of temporary file identities and does not save an invite for automatic reconnection. A matching name and size only suggest a candidate. The receiver verifies the header and compares each saved block against fresh SHA-256 hashes from the sender, restarting at the first mismatch. **Cancel transfer** discards an active partial. Temporary Watch Together streams and room-only downloads are session scoped.

KAIRO checks free space for the entire new selection on each drive, accounting for active downloads. If the selection will not fit, open its transfer details to retry or choose another folder. A second check during saving accounts for changed partial files.

## Connection details

**Direct** means Iroh selected a peer-to-peer path. **Relayed** means it selected a relay. The path can change during a transfer. The label stays hidden until Iroh reports a route. The sender omits a single route label when multiple receivers are active. The time in milliseconds measures an application heartbeat round trip, including the local helper and remote processing.

Transfer details show the configured rate limit, request window, retries and reused bytes when available. The window counts 1 MiB requests per file. A shared worker limit caps all files together. Compatible standalone peers can use up to 12 workers on links with longer round trips. Room downloads use at most four workers. A slow relay can still limit throughput.

## Download settings

In **Media Sharing → Settings**, choose a download folder, set a limit in KiB/s per connection group (0 means unlimited), or enable automatic Library import. Import adds the download folder as a Library root, so use a dedicated folder.

## Jams

Original downloads start off. **Share originals** lets the host allow the current local file or its Library album independently of Interactive mode. The selection remains available until it is replaced, sharing stops or the room ends. Guests can open the Music screen's album or track button to save available originals or search on Soulseek.

**Always share my albums** is off by default. As a host, enable it under **Share originals** to let everyone save the current local song and the other tagged tracks on its Library album. The offer follows playback. If KAIRO only knows a folder name, it shares just the playing track. You can still choose **Share this album** manually. **Track only** and **Revoke** override automatic sharing for the current song. **Stop sharing** turns it off.

Guests have their own **Always share my albums** switch in **Room sharing**, called **Share albums I add** in **Sharing settings**. It offers songs you add and their tagged albums together through **Originals from guest** until you turn it off or leave. Review the list before using **Accept all**. Each role can use automatic track sharing or automatic album sharing, one at a time.

To choose guest-owned files manually, first share the original file or album from Media Sharing. Enable **Offer originals in this Jam** on the sending screen before adding a matching track. The invite goes with the track to the room. Other listeners can explicitly connect to the guest through **Originals from guest**. Stopping that standalone share revokes its code. The normal queue audio copy still has the Jam size limit.

## Watch Together

The host opens **Playback source → Share original video** for a local file. This allows **all** room members to save that original. Guests open **Playback source** and choose one of three modes.

- **Stream** uses the normal adaptive stream.
- **Original quality** uses a temporary, seekable copy in the chosen download directory. Seeking prioritizes the block the player requests. Allow disk space for the entire file.
- **Download first** saves the complete file, then joins the current room position.

Both original modes use the file's own audio tracks and embedded subtitles. Separate external files are not part of the original. Streaming remains available for other guests. Once all active guests report original playback the host stops the video encoder. If a guest needs streaming again, the encoder restarts.

Speed depends on the sender's upload, the receiver's download, disk speed and whether Iroh can establish a direct route. Share codes are separate from KJ2 room invites.

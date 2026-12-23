# Media servers

Open **Library → Media servers → Add server** to connect a music library, video
server, network folder, or stream playlist. Save each server as a separate
connection. All saved connections appear in the Library's Media servers section. Server content opens as cover cards. Switch to **List** anytime. Recently opened pages are cached, and **Refresh** fetches a fresh page.

Use an item's **… → Add to Library** to show it in the regular Library. Choose **Add to Library** on a folder to include its subfolders, or open the server
and choose **Add server to Library**. The same item is added only once per server.
You can cancel before the import finishes. If a large import hits a limit, add
smaller folders individually. KAIRO stores the links and metadata, caches the artwork, and plays the original files from the server.

### Keep a server in sync

Open the folder you want to follow and choose **Add to Library → Keep in sync hourly**. Open another folder on the same server and choose **Library sync → Sync this folder too** to include it. To follow the whole server, start at its top level instead. Selected folders share one schedule and one pause control.

Use **Library sync → Sync interval** to choose 1, 6 or 24 hours. The default is one hour.
KAIRO checks the server now, after you start the player, and at the selected interval
while it’s running. You can also choose **Library sync → Sync now**.

A sync refreshes titles, artists, albums and cover references. A completed,
nonempty scan removes missing links that this subscription added. Items you
added manually stay in your Library. Removing an automatically added item
keeps it out of future scans for that subscription.

**Pause sync** stops scheduled checks, even after restarting. Choose **Resume sync** to continue. KAIRO can reuse completed folders for up to 24 hours. After that it starts a fresh scan. If the server is offline, KAIRO
keeps your saved catalog and retries after 15 minutes. A partial or empty scan
never replaces it. For libraries above the 20,000-item sync limit, import
individual folders instead. **Stop sync and keep items** turns off future checks.

In the regular Library, choose **Filter → Media servers** or **Local files**
to separate the two. Search for a server by name to narrow the results.

Online Media also links there. Open a server, then select a folder or album.
Click a media row to play it, or use **Queue** beside it.

Server artwork appears on browse rows where available. KAIRO uses the artwork
provided by Subsonic, Jellyfin, Emby, and compatible UPnP servers. WebDAV uses
images named `cover`, `folder`, or `front` in the current folder.

## Connection types

| Type | Suitable sources | Browsing |
| --- | --- | --- |
| Subsonic / OpenSubsonic | Navidrome, Airsonic, Gonic, and compatible servers | Albums, artists, music folders, server playlists, and track search |
| Jellyfin | Jellyfin music and video libraries | Libraries, folders, albums, films, series, episodes, and search |
| Emby | Emby music and video libraries | Libraries, folders, music, video, and search |
| WebDAV | Nextcloud, ownCloud, rclone, NAS shares, and other WebDAV servers | Media files and subfolders under the configured address |
| UPnP / DLNA | foobar2000 with its UPnP media-server component, and other ContentDirectory servers | Advertised media folders and playable HTTP resources |
| HTTP / playlists | Direct HTTP/HTTPS media, HLS, M3U, M3U8, and PLS | A direct stream or the entries of a stream playlist |

KAIRO connects through the selected protocol. A server does not need to use one
of the example product names. SMB and NFS shares already mounted by the operating
system remain accessible through the existing file browser.

## Add a connection

1. In **Connection**, choose a server type, a friendly name, and the server URL.
2. In **Sign in**, enter the account credentials or the server's supported API key
   or access token. WebDAV accepts Basic authentication; custom authorization
   headers are available in Advanced.
3. Choose **Test connection**, then **Save**.

For Jellyfin on this computer, try \`http://localhost:8096\` in a browser first.
KAIRO also accepts \`localhost:8096\` and removes the Jellyfin web player suffix
from pasted links such as \`http://localhost:8096/web/index.html#!/home\`.
If browsing is slow and Jellyfin listens on IPv4, try `http://127.0.0.1:8096`
to avoid waiting for a failed IPv6 connection on each request.
If Jellyfin runs on a different computer or NAS, use its network address instead.
Choose **Jellyfin** as the server type and sign in with your Jellyfin account.

Use the complete server base address, including a custom port or reverse-proxy
prefix, for example `https://media.example/music/`. WebDAV uses the actual DAV
folder address, which can differ from the website's login page. UPnP uses a
device-description XML URL. HTTP sources use the actual media or playlist URL.

Saved secrets are masked in the editor. Leaving a saved secret unchanged retains
it; clearing its field removes it. Removing a connection removes its saved sign-in
without deleting anything from the server.

## HTTPS connection errors

Open **Test connection** to check the server before saving it. KAIRO uses the
Windows certificate chain verifier on Windows and the system OpenSSL trust
settings on Linux. A loopback connection still checks the name in the URL.

The bundled Linux helper looks for a system CA bundle under `/etc/ssl` and
`/etc/pki` when its default `/usr/lib/ssl/cert.pem` is missing or empty.
An explicit `SSL_CERT_FILE` or `SSL_CERT_DIR` takes precedence. This affects
only media-server requests made by the bundled helper.

- **Name mismatch** means the address is missing from the certificate. If the
  certificate covers a DNS name, use that name in the URL and keep the port
  and any reverse-proxy prefix.
- **Untrusted certificate or missing issuer** means KAIRO could not build a
  trusted chain. Check that the server sends its intermediate certificates.
  For a private CA, verify the CA with the server administrator before trusting
  it. An explicit `SSL_CERT_FILE` selects OpenSSL with a PEM bundle for media
  requests on Windows.
- **Date errors** mean the certificate is outside its validity period. Check
  the device clock and the certificate dates.

For a server on another computer, test the same HTTPS hostname and port
from the computer running KAIRO. For example, replace the example host
and port below with the Jellyfin address, including any reverse-proxy prefix.

```sh
curl -sS -o /dev/null -w 'HTTP %{http_code}\n' https://media.example:8920/System/Info/Public
```

An HTTP response confirms that curl completed the TLS handshake. If curl
also reports a missing issuer, check the chain served by Jellyfin or its
reverse proxy and the trusted CAs on the client. Do not use a password,
token or private key for this check.

When reporting an error, share the message. Omit URLs with query parameters,
passwords, tokens and private keys.

## Tunnels and remote access

A reachable HTTP or HTTPS tunnel address works in the server URL field. KAIRO
keeps path prefixes when building requests. **Advanced → Request headers** accepts
a JSON object for access gateways or other server requirements. For example:

```json
{
  "X-Access-Key": "your-access-key"
}
```

For UPnP servers that still advertise internal addresses behind a tunnel, set
**Media URL override** to the externally reachable origin and optional path prefix.
The advertised control and media paths are then resolved under that address.
For example, `http://192.168.1.20:8888/content/42` can be reached through
`https://tunnel.example/player/content/42` with an override of
`https://tunnel.example/player/`.

**Discover** looks for UPnP media servers on the current local network. Multicast
discovery does not normally travel through a tunnel; use the device-description
URL directly for those connections. Foobar2000 must expose a UPnP media server;
its application name alone does not identify a connection address.

## Playback and saved items

Playback uses the original media stream. KAIRO does not request a reduced bitrate
or transcode server media for ordinary playback. Available codecs and seeking
depend on the source and mpv. Subsonic streams explicitly request the raw format;
Jellyfin and Emby streams request the original source.

Open M3U, M3U8, or PLS files in the server browser to choose their entries. KAIRO
resolves each entry through the saved connection, keeping authentication available
for protected media. Nested playlists are supported up to four levels. HLS
playlists remain continuous streams with normal seeking where the source allows it.

Media-server items can use the regular queue, saved playlists, favorites,
bookmarks, and playback history. KAIRO stores a `kairo-media://` reference and
resolves it through the saved connection when it is played. Passwords and temporary
stream tokens are kept out of those references. Exported references work in KAIRO
with the corresponding connection; they are not public sharing URLs.

The existing Music Jams and Watch Together paths can share a playing server item.
The host resolves the source and its authentication; room state contains the
displayed media information and shared stream, not the host's server credentials.
Watch Together uses the main player controls and its selected streaming quality. Returning from server playback restores the browsed folder, query, selection, and scroll position; Retry preserves that context after a connection error.

## Resource use and connection storage

Connecting alone does not start a whole-library scan. Scheduled folder sync runs while KAIRO is open. WebDAV search filters the current folder and UPnP search filters the current page.

Authenticated playback uses a temporary local helper. Closing or replacing the stream ends its session. Installed builds include the helper and require no separate Python installation. Windows protects saved connections with your user account. Linux stores them in an owner-only file.

## Protocol references

- [OpenSubsonic API](https://opensubsonic.netlify.app/docs/)
- [Jellyfin API](https://api.jellyfin.org/)
- [Emby developer API](https://dev.emby.media/)
- [WebDAV: RFC 4918](https://www.rfc-editor.org/rfc/rfc4918)
- [foobar2000 UPnP component](https://www.foobar2000.org/components/view/foo_upnp)

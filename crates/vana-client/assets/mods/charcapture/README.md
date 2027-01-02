# Character Capture

Port of [vanadreams-launcher charcapture](https://github.com/VanaDreams/vanadreams-launcher/tree/main/addons/charcapture) for vana-client, with built-in snapshot upload and import.

`//capture` writes a schema-1 JSON snapshot to `shared/charcapture/<Name>.json` in the client's mod data (`mod-data/.shared/charcapture/` on disk). `//capture show` repeats the last summary.

`//capture ui` opens the Character Capture window, where you can:
- View all snapshots in `mod-data/.shared/charcapture/`
- Capture a fresh snapshot for the current character
- Enter your VanaDreams login and **Send** a snapshot to VanaDreams
- **Request Import** and **Check Status** without leaving the client

You can also run `//capture send [login]`, `//capture import [login]`, and `//capture status [login]` from chat.

Use the same prep as the Ashita addon: zone once, open Merit Points, Job Points, and both Currencies tabs, switch jobs in your Mog House for skills, ride your chocobo if you have one, and switch to PUP once for your automaton.

Load the mod with `/lua load charcapture`, grant `packets.read`, `files.shared`, and `net` when asked, then `//capture` or `//capture ui`.

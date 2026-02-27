# Anonymous Nearby Chat (Offline)

Flutter app for nearby offline messaging using Google Nearby Connections (Bluetooth/Wi-Fi/Hotspot transport depending on device support).

## Implemented

- Nearby user discovery and connection requests
- Connection request with optional intro text + optional intro photo
- Direct chats + multi-user group chats
- Text messages, reply-to message, and disconnect
- Media send with size limits (image/video/audio/file)
- Voice recording + playback
- Local notifications for incoming messages; tap opens target chat
- SQLite persistence for peers, chats, messages, and attachments metadata
- Local attachment storage in app documents directory
- Android foreground keep-alive service to improve discovery continuity when UI is closed
- Auto-restart keep-alive service after device reboot (if discovery was enabled)

## Important behavior notes

- This implementation is primarily Android-focused.
- Discovery is improved by the Android foreground keep-alive service, but OEM battery restrictions can still stop background work on some devices.
- Nearby transport is offline LAN/proximity transport, not internet chat.

## Run

1. `flutter pub get`
2. Run on two physical Android devices:
   - `flutter run -d <device_id>`
3. Allow requested runtime permissions on both devices.
4. Enable discoverable mode on both devices.
5. Send connection request from one device and accept on the other.

## Data storage

- SQLite DB: `nearby_chat.db`
- Media files: app documents `media/` folder

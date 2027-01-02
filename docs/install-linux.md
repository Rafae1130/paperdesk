# Install on Linux

These steps are for Ubuntu 24.04, where Paperdesk was tested. Other distributions work the same way, with their own package names. You need a 64-bit PC (x86-64).

## 1. Install the tools

```bash
sudo apt update
sudo apt install git curl unzip xz-utils clang cmake ninja-build pkg-config libgtk-3-dev xdg-utils
```

Then install [Flutter](https://docs.flutter.dev/install), stable channel, version 3.50.4 or newer. The shortest way:

```bash
git clone --depth 1 -b stable https://github.com/flutter/flutter.git ~/flutter
echo 'export PATH="$HOME/flutter/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
flutter doctor
```

The lines "Flutter" and "Linux toolchain" should have a tick.

## 2. Build Paperdesk

```bash
git clone https://github.com/Rafae1130/paperdesk.git
cd paperdesk
flutter build linux --release
```

The first build downloads some packages and takes a few minutes.

## 3. Put it in its place

The finished app is the whole folder `build/linux/x64/release/bundle`, not only the program in it. Copy the folder to where you want to keep it, and add an entry to the application menu:

```bash
mkdir -p ~/.local/opt/paperdesk ~/.local/share/applications
cp -r build/linux/x64/release/bundle/. ~/.local/opt/paperdesk/
cp web/icons/Icon-512.png ~/.local/opt/paperdesk/icon.png
cat > ~/.local/share/applications/dev.paperdesk.paperdesk.desktop <<END
[Desktop Entry]
Type=Application
Name=Paperdesk
Comment=Read and mark up PDFs
Exec=$HOME/.local/opt/paperdesk/paperdesk
Icon=$HOME/.local/opt/paperdesk/icon.png
Categories=Office;Viewer;
END
```

Paperdesk is now in your application menu. You can also start it with `~/.local/opt/paperdesk/paperdesk`.

## 4. Talking with the chat (optional)

The voice chat uses the recorder and the voice of your system. Most desktops have them already; if not:

```bash
sudo apt install pulseaudio-utils speech-dispatcher
```

## 5. Sync

Follow [Connecting Google Drive](google-drive.md) and make a client of the type **Desktop app**.

## Update

Close Paperdesk first. Then, in the `paperdesk` folder:

```bash
git pull
flutter build linux --release
cp -r build/linux/x64/release/bundle/. ~/.local/opt/paperdesk/
```

Your papers and marks are stored elsewhere, so an update does not touch them.

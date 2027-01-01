# Install on Windows

You need Windows 10 or 11 (64-bit) and about 15 GB of free space, most of it for Visual Studio.

## 1. Install the tools

1. [Git for Windows](https://git-scm.com/download/win).
2. [Visual Studio](https://visualstudio.microsoft.com/downloads/) (the free Community edition is enough). In its installer, tick **Desktop development with C++**. Visual Studio Code is a different program and does not replace it.
3. [Flutter](https://docs.flutter.dev/install), stable channel, version 3.50.4 or newer. Add its `bin` folder to your `PATH`.
4. Turn on **Developer Mode** in the Windows settings (press Win+R and enter `ms-settings:developers`). Flutter needs it to link its plugins.

Open a new PowerShell window and check that the lines "Flutter" and "Visual Studio" have a tick:

```powershell
flutter doctor
```

## 2. Build Paperdesk

```powershell
git clone https://github.com/Rafae1130/paperdesk.git
cd paperdesk
flutter build windows --release
```

The first build downloads some packages and takes a few minutes.

## 3. Put it in its place

The finished app is the whole folder `build\windows\x64\runner\Release`, not only the `.exe` in it. Copy the folder to where you want to keep it:

```powershell
New-Item -ItemType Directory -Force "$env:LOCALAPPDATA\Programs\Paperdesk" | Out-Null
Copy-Item -Recurse -Force build\windows\x64\runner\Release\* "$env:LOCALAPPDATA\Programs\Paperdesk"
& "$env:LOCALAPPDATA\Programs\Paperdesk\paperdesk.exe"
```

To find it in the Start menu, right-click `paperdesk.exe` and choose **Pin to Start**.

If Windows says that `VCRUNTIME140.dll` is missing on another computer, install the [Visual C++ Redistributable](https://aka.ms/vs/17/release/vc_redist.x64.exe) there.

## 4. Sync

Follow [Connecting Google Drive](google-drive.md) and make a client of the type **Desktop app**.

## Update

Close Paperdesk first. Then, in the `paperdesk` folder:

```powershell
git pull
flutter build windows --release
Copy-Item -Recurse -Force build\windows\x64\runner\Release\* "$env:LOCALAPPDATA\Programs\Paperdesk"
```

Your papers and marks are stored elsewhere, so an update does not touch them.

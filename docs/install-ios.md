# Install on the iPad and iPhone

Paperdesk is not in the App Store. On the iPad it is a web app that you open from the Home Screen: it has its own icon, fills the screen, works offline and takes the Apple Pencil. You need no Mac and no Apple developer account, and it does not run out after seven days as self-signed apps do.

For this, you put the app on a web address of your own. The guide uses [Cloudflare Pages](https://pages.cloudflare.com), which is free. Only the app is stored there. Your PDFs and marks stay on the iPad and in your Google Drive.

The app was made for the iPad. It should also open on an iPhone, but the small screen has not been tested.

## 1. Build the web version

You do this once, on a Windows or Linux computer. It needs:

- Git and Flutter, as in steps 1 and 2 of the guide for [Windows](install-windows.md) or [Linux](install-linux.md). Visual Studio, clang and the other C++ tools are not needed for the web version.
- [Python 3](https://www.python.org/downloads/) and [Node.js](https://nodejs.org), version 22.19 or newer.

On Windows, type the commands of this guide in **Git Bash**, which comes with Git.

```bash
git clone https://github.com/Rafae1130/paperdesk.git
cd paperdesk
bash tool/build_web.sh
```

The finished web version is in `build/web`. Use this script and not `flutter build web` alone, because the script also prepares the offline start.

## 2. Put it online

Make a free account at [cloudflare.com](https://dash.cloudflare.com/sign-up). Then choose a name for your address. It has to be different from everyone else's, so replace `my-paperdesk` with your own in all these commands:

```bash
npx wrangler login
npx wrangler pages project create my-paperdesk --production-branch main
npx wrangler pages deploy build/web --project-name my-paperdesk --branch main
```

The address is then `https://my-paperdesk.pages.dev`. Cloudflare may add a few letters if the name is taken; the second command shows the real one.

Keep this address. The papers on the iPad belong to it, and a new address starts empty.

## 3. Prepare the syncing

Follow [Connecting Google Drive](google-drive.md) and make a client of the type **TVs and Limited Input devices**, in the same Google project as the one for your computer. Then store its ID and its secret at Cloudflare. Each command asks for the value, so it does not end up in a file:

```bash
npx wrangler pages secret put GOOGLE_CLIENT_ID --project-name my-paperdesk
npx wrangler pages secret put GOOGLE_CLIENT_SECRET --project-name my-paperdesk
npx wrangler pages deploy build/web --project-name my-paperdesk --branch main
```

The last command is needed again, because Cloudflare uses new secrets only from the next upload on.

Everyone who knows your address can open the app, but not your papers: each person signs in to their own Drive.

## 4. Add it to the Home Screen

1. Open your address in **Safari** on the iPad.
2. Tap **Share**, then **Add to Home Screen**, then **Add**.
3. From now on, open Paperdesk with its icon. A tab in Safari keeps its own separate papers, and the iPad may delete them after a week without a visit.
4. Tap the cloud button at the top of Paperdesk. It shows a code that you enter at [google.com/device](https://www.google.com/device).

Syncing works while Paperdesk is open. iPadOS does not let web apps go on in the background, so give it a few seconds before you leave it. The sign beside each paper shows when everything is synced.

## Update

```bash
git pull
bash tool/build_web.sh
npx wrangler pages deploy build/web --project-name my-paperdesk --branch main
```

The iPad loads the new version by itself. Your papers and marks stay.

## Without Cloudflare

Any host that serves `build/web` over https can show the app, but connecting Google Drive and the chat need `web/_worker.js`, which is written for Cloudflare. To try the web version on your own computer, run `node tool/web_server.mjs` and open `http://localhost:8090`.

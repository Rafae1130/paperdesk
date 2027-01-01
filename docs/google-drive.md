# Connecting Google Drive

Google lets an app use Drive only if it is registered. Paperdesk has no shared registration, so you make one for yourself. It is free, takes about ten minutes, and you do it once for all your devices.

Google changes the names of its pages now and then, so a button may be called slightly differently from what is written here.

## 1. Make a project

1. Open [console.cloud.google.com](https://console.cloud.google.com) and sign in with the Google account whose Drive you want to use.
2. Choose **New project** in the project list at the top, name it `Paperdesk`, and select it.
3. Open **APIs & Services → Library**, search for **Google Drive API** and press **Enable**.

## 2. Describe the app

1. Open **Google Auth Platform** and press **Get started**.
2. Enter `Paperdesk` as the name and your own e-mail address.
3. As the audience, choose **Personal** if Google offers it. Then only you can sign in, and you can skip step 4 below. Otherwise choose **External**.
4. With **External**, open **Audience** and add your own address under **Test users**.

In the "Testing" state of an External app, Google ends the sign-in after seven days, and you have to connect again. To avoid that, press **Publish app** on the **Audience** page. Google first asks for a homepage and a privacy policy on the **Branding** page. If you set up the [iPad version](install-ios.md), its address can serve as both: the address itself, and the address followed by `/privacy`.

## 3. Make a client for each kind of device

Open **Clients → Create client**. Make both clients in the same project, because Drive shows an app only the files of its own project.

| For | Application type | What you do with it |
|---|---|---|
| Windows and Linux | **Desktop app** | Download the JSON file. Paperdesk asks for it when you connect. |
| iPad and iPhone | **TVs and Limited Input devices** | Keep the client ID and the client secret for the [iPad guide](install-ios.md). |

The type for the iPad is not "iOS", because the iPad version is a web app that signs in with a short code.

Keep the JSON file and the secret to yourself, and never add them to a public repository.

## 4. Connect

On Windows and Linux:

1. Press the cloud button at the top of Paperdesk and choose the JSON file.
2. Your browser opens Google's sign-in page. Sign in and tick the access to Drive.
3. If Google warns that it has not checked the app, that is because you registered it yourself. Choose **Advanced**, then go on.

On the iPad, press the same button. Paperdesk shows a code that you enter at [google.com/device](https://www.google.com/device).

Use the same Google account on all devices.

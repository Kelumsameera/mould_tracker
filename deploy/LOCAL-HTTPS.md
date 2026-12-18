# Tool Tracker: LAN HTTPS and biometric login

> 2026-12-18: moved to the Windows server 192.168.0.130 with a **new CA** (the old
> NUC CA key was lost with the NUC). Every device must install the new CA once, and
> passkeys must be enrolled again for the new hostname. Android app 2.3.1+ embeds it.

App: **[Tool Tracker](https://tools.192.168.0.130.sslip.io:8444)**

Connect each device to the same LAN as the server (DESKTOP-SM5M2TO). The hostname resolves to the
private address 192.168.0.130 using [sslip.io DNS](https://nip.io/); it does not
make the app publicly accessible. DNS access is needed to resolve this name.
Keep the server at 192.168.0.130. If that address changes, the hostname, certificate,
and passkey configuration need updating; previously enrolled passkeys remain
bound to their original hostname.

Install the **Tool Tracker LAN Root CA 2026** on every device before using the HTTPS
app. Download only the public certificate/profile below; private keys stay on
the server. Certificate SHA-256 fingerprint:

```text
8F:98:BB:AD:BE:6B:7C:78:39:A2:F2:6C:9D:51:B2:E7:DE:E8:28:3F:07:F3:EF:0C:BD:26:E2:34:9B:EC:59:C4
```

## Windows

Download [the certificate](http://192.168.0.130:8081/tool-tracker-root-ca.cer).
Double-click it, choose **Install Certificate → Current User → Place all
certificates in the following store → Trusted Root Certification Authorities**,
then Finish. Approve the Windows security confirmation for **Tool Tracker LAN
Root CA**. Close and reopen Chrome/Edge, then open the HTTPS app.

The same operation in PowerShell:

```powershell
Import-Certificate -FilePath .\tool-tracker-root-ca.cer -CertStoreLocation Cert:\CurrentUser\Root
```

This trusts the certificate for the current Windows user. Repeat for other
Windows accounts or PCs. [Microsoft certificate import documentation](https://learn.microsoft.com/en-us/powershell/module/pki/import-certificate).

## Android

Download [the CA certificate](http://192.168.0.130:8081/tool-tracker-root-ca.crt).
In Settings, open **Security & privacy → More security settings → Encryption &
credentials → Install a certificate → CA certificate**, and select the file.
Confirm using the device PIN when prompted. Menu names vary by manufacturer.
Restart Chrome and open the HTTPS app.
[Google's certificate instructions](https://support.google.com/pixelphone/answer/2844832).

## iPhone / iPad

Open [the installation profile](http://192.168.0.130:8081/tool-tracker-lan.mobileconfig)
in Safari and allow the download. In **Settings → General → VPN & Device
Management**, install **Tool Tracker LAN HTTPS**.

Then open **Settings → General → About → Certificate Trust Settings** and enable
full trust for **Tool Tracker LAN Root CA**. Installing the profile alone does
not enable SSL trust. [Apple's trust instructions](https://support.apple.com/en-us/102390).

## Add a passkey

1. Open the HTTPS app without a certificate warning and sign in with your email
   and password. Your HTTP session will not carry over to the new hostname.
2. In the sidebar, open **Passkeys / Biometric login**.
3. Enter your current password and a device name, then choose **Add a passkey**.
4. Complete the device's fingerprint, Face ID, Windows Hello or PIN prompt.
5. Sign out and choose the biometric login button to test your passkey.

Keep password login available for recovery. Passkey enrollment and the final
biometric prompt must be completed by the person using each device.

## Install as an app (PWA)

The setup page also provides the Windows x64 installer and Android APK under
`/downloads/` (version 2.1.0). Nginx serves these finished artifacts from
`deploy/lan-certificates/downloads/` on HTTP and HTTPS. Check `SHA256SUMS.txt`
after uploading a release. See [native build instructions](../native/README.md).
Windows currently has no publisher signature; the Android APK uses the local
release signing key. Apple native files are not released until Mac/Xcode and
the owner's Apple signing/distribution setup are available.

Share **http://192.168.0.130:8081/install.html** with factory users. This public
setup page opens before certificate trust is configured and includes certificate
downloads and app installation steps for Android, iPhone/iPad, Windows and Mac.
It is also available at `/install.html` on the HTTPS app. To update the HTTP copy,
copy `frontend/public/install.html` to `deploy/lan-certificates/install.html` on
the server; the existing Nginx certificate-directory mount serves it. Validate and
reload the Nginx configuration after adding the `/install.html` location.

After trusting the certificate, open the HTTPS app and choose **Install app**
in the sidebar or on the login page. Chrome/Edge on Windows and Android can show
a native install prompt. On iPhone/iPad, open Safari and choose **Share → Add to
Home Screen**. The installed app opens in its own window with the Tool Tracker
icon. It uses the same HTTPS hostname as browser/passkey login.

The PWA has an offline fallback screen and caches public static assets. Tool
data and account/API responses are not cached, and changes require a live LAN
connection. It does not queue tool changes offline.

## Server administration

Compose overlay `compose.https.yaml` adds HTTPS port 8444 to the proxy, rendered from
`deploy/https/nginx-https.conf.template`. HTTP port 8081 redirects to HTTPS, except
`/install.html`, the certificate downloads, `/downloads/` and `/api/health`.
Enabled in the server's root `.env` (`/opt/tool-tracker/app/.env`):

```dotenv
COMPOSE_FILE=compose.yaml:compose.https.yaml
TLS_HOST=tools.192.168.0.130.sslip.io
HTTPS_PORT=8444
TLS_DIR=/opt/tool-tracker/tls
LAN_PUBLIC_DIR=/opt/tool-tracker/lan-certificates
APP_ORIGIN=https://tools.192.168.0.130.sslip.io:8444
WEBAUTHN_ORIGIN=https://tools.192.168.0.130.sslip.io:8444
WEBAUTHN_RP_ID=tools.192.168.0.130.sslip.io
COOKIE_SECURE=true
```

CA private key: `/opt/tool-tracker/ca` (root only, never copy it off the server; back
it up securely). Server certificate/key: `/opt/tool-tracker/tls`, mounted read-only.
Public files, `install.html` and `downloads/`: `/opt/tool-tracker/lan-certificates`.
Windows firewall rule `TT-App-8444` and Hyper-V rule `TT-App-8444-HV` allow port 8444.

Certificates are made by `deploy/https/make-lan-certs.sh <hostname> <ip>` (as root in
the WSL distro). It reuses the existing CA, so re-running it before the server
certificate expires (825 days; current one ends 2029-03-22) keeps device trust and
passkeys. Then `docker compose restart proxy`. To update the HTTP setup page, copy
`frontend/public/install.html` to `/opt/tool-tracker/lan-certificates/install.html`.

## Combined Windows setup (2.3.1+)

Open `http://192.168.0.130:8081/` on the factory network to reach the
installation page using the LAN IP, before browser certificate trust is configured.
Windows 2.3.1 includes the public factory CA in its installer. Accept the Windows
certificate prompt during setup. Android already embeds this CA in the APK.
Browser/PWA setup on Android and Apple still uses the device trust steps above.

Publish the Windows installer and `windows-latest.json` together, copy
`frontend/public/install.html` into the mounted certificate directory, and validate
Nginx configuration before reloading it. The page resolves download filenames
from the published Windows/Android feeds with release links as fallbacks.

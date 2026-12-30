# Releasing Quarry Manager (Android)

App ID: `com.hnh.quarrymanager`. Version: `version:` in `pubspec.yaml`
(`1.0.0+1` = version name 1.0.0, build number 1). Raise the build number
for every upload; the Play Store refuses a number it has already seen.

## 1. Create the upload key (once)

Keep the `.jks` file and both passwords somewhere safe and backed up
(a password manager). Losing them means you can no longer update the app
yourself.

```powershell
keytool -genkey -v -keystore C:\keys\quarry-manager-upload.jks `
  -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

`keytool` ships with Java (Android Studio's JDK:
`"C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe"`).

## 2. Point the build at it

Create `android/key.properties` (git-ignored, never commit it):

```properties
storePassword=<the keystore password>
keyPassword=<the key password>
keyAlias=upload
storeFile=C:\\keys\\quarry-manager-upload.jks
```

With this file present, release builds are signed with the upload key.
Without it they fall back to the debug key, which the Play Store rejects.

## 3. Build the bundle

The Supabase settings are compiled in, exactly as in `.vscode/launch.json`:

```powershell
flutter build appbundle --release `
  --dart-define=SUPABASE_URL=https://txzlonfykslnpafzxomh.supabase.co `
  --dart-define=SUPABASE_PUBLISHABLE_KEY=<publishable key>
```

Upload `build/app/outputs/bundle/release/app-release.aab` in the Play
Console. Only the publishable key goes into the app; the service-role key
never does. A build without these two values opens on a configuration error
screen instead of the login screen.

## Before the first upload

- Replace the default Flutter launcher icon: the `ic_launcher.png` files in
  `android/app/src/main/res/mipmap-*` (and `ios/Runner/Assets.xcassets/AppIcon.appiconset`).
  The Play Console also needs a 512×512 icon and a 1024×500 feature graphic.
- Enrol in Play App Signing when the Console offers it (the default).
- Fill in the store listing, privacy policy and Data safety form: the app
  collects names, phone numbers and business records, and uses the camera
  for bill photos.

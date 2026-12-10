#!/bin/bash
# Cold-start script for the DiDi-on-Codespaces rig.
# Repo: /workspaces/kvm-probe (survives rebuild). APKs: /workspaces/kvm-probe/didi716
# APK source: https://apkbog.com/en/apk/didi-rider/7.7.16 -> "APKS for arm64-v8a" (411 MB zip:
#   DiDi-7.7.16.apk + config.arm64_v8a.apk + config.xxhdpi.apk; base SHA-256 21521dc0...4911f8;
#   cert CN=99Taxis, SHA-256 97A0163C...769FB2). The armeabi-v7a bundle will NOT install.
set -euo pipefail
export ANDROID_HOME=/workspaces/android-sdk
export PATH=$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH
APKDIR=/workspaces/kvm-probe/didi716
AVD=test
PKG=com.didiglobal.passenger
step(){ echo "STEP: $*"; }

step "kvm device"
ls -l /dev/kvm
sudo chmod 666 /dev/kvm

step "host libraries"
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  libx11-xcb1 libxcb1 libxcb-dri3-0 libxdamage1 libxfixes3 libxext6 libpulse0 libnss3 libxkbfile1

if [ ! -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ]; then
  step "fetching cmdline-tools"
  cd /tmp && curl -sSLo cmdtools.zip https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip
  rm -rf /tmp/cmdline-tools && unzip -q -o cmdtools.zip -d /tmp
  mkdir -p "$ANDROID_HOME/cmdline-tools" && mv /tmp/cmdline-tools "$ANDROID_HOME/cmdline-tools/latest"
fi
yes | sdkmanager --licenses >/dev/null 2>&1 || true
step "sdk packages"
sdkmanager "platform-tools" "emulator" "system-images;android-34;google_apis_playstore;x86_64"

if [ ! -f "$HOME/.android/avd/$AVD.ini" ]; then
  step "creating avd"
  echo no | avdmanager create avd -n "$AVD" -k "system-images;android-34;google_apis_playstore;x86_64" --device pixel_6 --force
fi

step "booting emulator"
adb start-server
if ! adb devices | grep -q emulator-5554; then
  nohup emulator -avd "$AVD" -no-window -no-audio -no-boot-anim -no-metrics -no-snapshot \
    -gpu swiftshader_indirect -cores 4 -memory 4096 > /tmp/emu.log 2>&1 &
  timeout 300 adb wait-for-device
fi
B=""
for i in $(seq 1 60); do B=$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r'); [ "$B" = "1" ] && break; sleep 10; done
step "boot_completed=$B"

step "installing didi"
if ! adb shell pm list packages | grep -q "$PKG"; then
  adb install-multiple -r -t "$APKDIR/DiDi-7.7.16.apk" "$APKDIR/config.arm64_v8a.apk" "$APKDIR/config.xxhdpi.apk"
fi
adb shell dumpsys package "$PKG" | grep -E "versionName|primaryCpuAbi"

step "permissions (without these it hangs on the splash screen)"
for x in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS READ_PHONE_STATE; do
  adb shell pm grant "$PKG" "android.permission.$x" 2>/dev/null || true
done
adb shell settings put secure location_mode 3

step "launch"
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
sleep 20
adb shell input tap 540 1975
sleep 15
adb shell dumpsys activity activities | grep -E "topResumedActivity" | head -1
echo SETUP_DONE

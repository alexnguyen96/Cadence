#!/bin/sh
# Makes the key that signs your Android builds. Run it once, then store the two
# printed values as repository secrets. Whoever has them can make an update
# your phone accepts, so keep them out of the repository.
#
#     tool/android_key.sh ~/cadence.jks
set -eu
file=${1:?Give a file for the key, outside of the repository}
[ ! -e "$file" ] || { echo "$file exists already" >&2; exit 1; }
password=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
keytool -genkeypair -keystore "$file" -storepass "$password" -alias cadence \
  -keyalg RSA -keysize 4096 -validity 10000 -dname CN=Cadence 2>/dev/null
chmod 600 "$file"
echo "ANDROID_KEYSTORE_PASSWORD"
echo "$password"
echo
echo "ANDROID_KEYSTORE_BASE64"
base64 < "$file" | tr -d '\n'
echo

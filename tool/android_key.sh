#!/bin/sh
# Sets up the key that signs your Android builds, so an update installs over the
# last version. Run it once, on Linux or a Mac:
#
#     tool/android_key.sh
#
# It makes the key, asks you to confirm in the browser that it may use your
# GitHub account, stores the key there as two repository secrets, and starts a
# build. Whoever has the key can make an update that your phone accepts, so it
# stays on this computer, in ~/canto-signing. GitHub cannot give it back: keep a
# copy of that folder somewhere safe. Run again, it uses the key it has. The names
# are from when the app was called Canto, so that it finds a key from back then.
#
#     tool/android_key.sh --make key.jks password.txt
#
# only makes a key.
set -eu
umask 077

say() { printf '%s\n' "$*"; }
fail() { say "$*" >&2; exit 1; }

# make <key file> <password file>
make() {
  command -v openssl > /dev/null || fail "This needs openssl."
  part=$(mktemp -d)
  CADENCE_PASSWORD=$(openssl rand -hex 24)
  export CADENCE_PASSWORD
  {
    openssl req -x509 -newkey rsa:4096 -sha256 -days 10000 -subj /CN=Cadence \
      -keyout "$part/key" -passout env:CADENCE_PASSWORD -out "$part/certificate" &&
      openssl pkcs12 -export -name canto -in "$part/certificate" -inkey "$part/key" \
        -passin env:CADENCE_PASSWORD -passout env:CADENCE_PASSWORD -out "$part/store"
  } 2> "$part/log" || { cat "$part/log" >&2; rm -rf "$part"; exit 1; }
  say "$CADENCE_PASSWORD" > "$2"
  mv "$part/store" "$1"
  unset CADENCE_PASSWORD
  rm -rf "$part"
}

if [ "${1:-}" = --make ]; then
  make "${2:?Give a file for the key}" "${3:?Give a file for its password}"
  exit
fi
[ $# = 0 ] || fail "Usage: tool/android_key.sh"

cd "$(dirname "$0")/.."
origin=$(git remote get-url origin 2> /dev/null) || fail "This is no copy of a repository on GitHub."
repo=$(say "$origin" | sed -n 's#^.*github\.com[:/]\{1,2\}\([^/]*/[^/]*\)$#\1#p' | sed 's/\.git$//')
[ -n "$repo" ] || fail "$origin is not on GitHub."

# The key, new or from the last time.
folder=${CANTO_SIGNING:-$HOME/canto-signing}
key=$folder/canto.jks password=$folder/password.txt
if [ -s "$key" ] && [ -s "$password" ]; then
  say "Using the key in $folder."
else
  [ ! -e "$key" ] || fail "$key is there, but its password is not. Move it away or restore $password."
  mkdir -p "$folder"
  make "$key" "$password"
  say "Made a key in $folder."
fi

# GitHub's own command line tool, borrowed for as long as this runs if it is not
# installed.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' INT TERM
if command -v gh > /dev/null; then
  gh=gh
else
  version=2.108.0
  case $(uname -s)-$(uname -m) in
    Linux-x86_64) file=linux_amd64.tar.gz sum=09e70fd99387e52be0194131aafbac111d3404970ccc0a936f77654bba5f691e ;;
    Linux-aarch64) file=linux_arm64.tar.gz sum=46bb1b078dc84ce817b6a14dc1eeb3e1d7c7e6c16f61a84b73ed8a2f4466df02 ;;
    Darwin-x86_64) file=macOS_amd64.zip sum=6cbee34b495083414c5d24539741b1cd0628ac96f8ee1007ca205f1a4a3f50c4 ;;
    Darwin-arm64) file=macOS_arm64.zip sum=1d64e18a3b08c9c22109179b4c7e71efee59851afdcf36a67f0dbedbb77dc509 ;;
    *) fail "Install GitHub's command line tool from https://cli.github.com and run this again." ;;
  esac
  say "Fetching GitHub's command line tool…"
  curl -fsSL --retry 3 -o "$work/$file" \
    "https://github.com/cli/cli/releases/download/v$version/gh_${version}_$file"
  got=$(openssl dgst -sha256 "$work/$file" | sed 's/^.*= *//')
  [ "$got" = "$sum" ] || fail "The download is not what it should be."
  mkdir "$work/gh"
  case $file in
    *.zip) unzip -q "$work/$file" -d "$work/gh" ;;
    *) tar -xzf "$work/$file" -C "$work/gh" ;;
  esac
  gh=$(find "$work/gh" -type f -name gh -path '*/bin/*')
fi

# A sign-in that is not there already is forgotten at the end.
if ! "$gh" auth token > /dev/null 2>&1; then
  export GH_CONFIG_DIR="$work/account"
  say "Confirm in the browser that GitHub's tool may use your account:"
  "$gh" auth login --hostname github.com --git-protocol ssh --skip-ssh-key --web --insecure-storage
fi

base64 < "$key" | tr -d '\n' | "$gh" secret set ANDROID_KEYSTORE_BASE64 --repo "$repo"
tr -d '\n' < "$password" | "$gh" secret set ANDROID_KEYSTORE_PASSWORD --repo "$repo"
say "Stored the key in $repo."

# Without this, the next change to main would be the first signed build.
if "$gh" workflow run canto.yml --repo "$repo" --ref main; then
  say "GitHub is building a signed app now. It takes about 20 minutes:"
  say "https://github.com/$repo/actions"
fi
say
say "Uninstall the Cadence that is on your phone once, then install the new one."
say "Updates install over it from then on. Keep a copy of $folder."

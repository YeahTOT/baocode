const codexLinuxArchive =
    'https://github.com/openai/codex/releases/download/rust-v0.177.3/codex-x86_64-unknown-linux-musl.tar.gz';
const codexLinuxArchiveSha256 =
    'bd983f2a0525cef736287e86eccc741b51867252eea891ecc2967ad6c83e191a';

/// Runs only following an explicit Install click on the selected SSH host.
/// User-controlled paths are positional arguments, not interpolated shell.
const codexSshInstallScript = r'''
set -eu
umask 077
home="$(realpath -e -- "$1")"
root="$(realpath -m -- "$home/.baocode-server/codex-direct/0.177.3")"
case "$root" in "$home"/*) ;; *) exit 21 ;; esac
[ "$(uname -m)" = x86_64 ] || exit 22
mkdir -p -- "$root"
[ "$(realpath -e -- "$root")" = "$root" ] || exit 21
target="$root/codex"
digest_matches() {
  [ -f "$1" ] && [ ! -L "$1" ] &&
    [ "$(sha256sum -- "$1" | cut -d' ' -f1)" = "$2" ]
}
if [ -e "$target" ] || [ -L "$target" ]; then
  digest_matches "$target" "$4" || exit 23
  exit 0
fi
stage="$(mktemp -d "$root/.download.XXXXXXXX")"
cleanup() { rm -rf -- "$stage"; }
trap cleanup EXIT
trap 'exit 24' HUP INT TERM
curl --proto '=https' --proto-redir '=https' -fsSL --retry 1 --max-time 180   --max-filesize 180000000 -o "$stage/archive.tgz" "$2"
digest_matches "$stage/archive.tgz" "$3" || exit 25
tar --no-same-owner --no-same-permissions -xzf "$stage/archive.tgz" -C "$stage"   codex-x86_64-unknown-linux-musl
binary="$stage/codex-x86_64-unknown-linux-musl"
digest_matches "$binary" "$4" || exit 26
chmod 700 -- "$binary"
# Publish atomically without replacing an existing user or companion binary.
ln -T -- "$binary" "$target" 2>/dev/null || digest_matches "$target" "$4"
''';

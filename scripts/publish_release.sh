#!/bin/zsh
# Build & Package an OTA Auto-Update release for TNDP x FCXPVN x Multiplysound (GitHub Releases or Custom Server)
# Usage:
#   ./scripts/publish_release.sh <version> "<release_notes>" [github_owner/repo] [--upload]
# Example:
#   ./scripts/publish_release.sh 1.3.0 "Thêm tính năng mới và tối ưu tốc độ" rommabu/tndp-multiplysound-optimized --upload
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)

NEW_VER="${1:-}"
NOTES="${2:-Cập nhật tính năng và cải thiện hiệu năng.}"
GH_REPO="${3:-}"
DO_UPLOAD="${4:-}"

if [ -z "$NEW_VER" ]; then
  echo "Cách dùng: ./scripts/publish_release.sh <phiên_bản> \"<ghi_chú_cập_nhật>\" [owner/repo] [--upload]"
  echo "Ví dụ:     ./scripts/publish_release.sh 1.3.0 \"Thêm preset và tối ưu Video AI\" rommabu/tndp-multiplysound-optimized --upload"
  exit 1
fi

NEW_VER="${NEW_VER#v}"

python3 - "$NEW_VER" "$GH_REPO" <<'PY'
import json, sys, os
ver = sys.argv[1]
repo = sys.argv[2]
path = "update_config.json"
cfg = {"version": "1.0.0", "build": 1, "github_repo": "rommabu/tndp-multiplysound-optimized", "manifest_url": "", "remote_config_url": ""}
if os.path.exists(path):
    with open(path) as f:
        cfg.update(json.load(f))
old_ver = cfg.get("version")
cfg["version"] = ver
if old_ver != ver:
    cfg["build"] = int(cfg.get("build", 1)) + 1
if repo and not repo.startswith("--"):
    cfg["github_repo"] = repo
with open(path, "w") as f:
    json.dump(cfg, f, indent=2, ensure_ascii=False)
    f.write("\n")
print(f"Updated update_config.json -> v{cfg['version']} (build {cfg['build']}) repo='{cfg['github_repo']}'")
PY

chmod +x scripts/build_app.sh
./scripts/build_app.sh

REL_DIR="$ROOT/dist/release"
rm -rf "$REL_DIR"
mkdir -p "$REL_DIR"

ZIP_NAME="TNDP-x-FCXPVN-x-Multiplysound-MacOS-${NEW_VER}.zip"
ZIP_PATH="$REL_DIR/$ZIP_NAME"

# Create compact app-only OTA zip preserving macOS signatures & resource forks
ditto -c -k --sequesterRsrc --keepParent "$ROOT/dist/TNDP x FCXPVN x Multiplysound.app" "$ZIP_PATH"

SHA256=$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')
SIZE_BYTES=$(stat -f%z "$ZIP_PATH")
PUB_DATE=$(date +%Y-%m-%d)

python3 - "$NEW_VER" "$NOTES" "$ZIP_NAME" "$SHA256" "$SIZE_BYTES" "$PUB_DATE" "$REL_DIR/version.json" <<'PY'
import json, sys
ver, notes, zip_name, sha, size_b, pub_date, out_path = sys.argv[1:]
cfg = json.load(open("update_config.json"))
repo = cfg.get("github_repo", "").strip()
if repo:
    zip_url = f"https://github.com/{repo}/releases/download/v{ver}/{zip_name}"
    rc_url = f"https://raw.githubusercontent.com/{repo}/main/remote_config.json"
else:
    zip_url = zip_name
    rc_url = "remote_config.json"

manifest = {
    "version": ver,
    "build": cfg.get("build", 1),
    "published_at": pub_date,
    "notes": notes,
    "zip_url": zip_url,
    "sha256": sha,
    "size_bytes": int(size_b),
    "remote_config_url": rc_url
}
with open(out_path, "w") as f:
    json.dump(manifest, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY

[ -f "$ROOT/remote_config.json" ] && cp "$ROOT/remote_config.json" "$REL_DIR/remote_config.json"

echo ""
echo "========================================================"
echo "✓ Đã đóng gói bản cập nhật OTA v${NEW_VER} tại: $REL_DIR"
echo "  - $ZIP_NAME ($(du -h "$ZIP_PATH" | awk '{print $1}'))"
echo "  - SHA-256: $SHA256"
echo "  - version.json & remote_config.json"
echo "========================================================"

FINAL_REPO=$(python3 -c 'import json; print(json.load(open("update_config.json")).get("github_repo",""))')
OTA_GIT="/Users/macbook/.gemini/antigravity/scratch/fcxp-ota-repo"
if [[ "$GH_REPO" == "--upload" || "$DO_UPLOAD" == "--upload" ]] && [ -n "$FINAL_REPO" ]; then
  if [ -d "$OTA_GIT/.git" ]; then
    cp "$REL_DIR/version.json" "$OTA_GIT/version.json"
    [ -f "$ROOT/remote_config.json" ] && cp "$ROOT/remote_config.json" "$OTA_GIT/remote_config.json"
    (cd "$OTA_GIT" && git add version.json remote_config.json && (git diff --cached --quiet || git commit -m "Release v${NEW_VER} OTA manifest & remote config") && git push origin main) || true
  fi
  GH_BIN="$(command -v gh || echo /opt/homebrew/bin/gh)"
  if [ -x "$GH_BIN" ]; then
    echo "→ Đang tải bản phát hành v${NEW_VER} lên GitHub Releases ($FINAL_REPO)…"
    if "$GH_BIN" release view "v${NEW_VER}" --repo "$FINAL_REPO" >/dev/null 2>&1; then
      "$GH_BIN" release upload "v${NEW_VER}" \
        "$ZIP_PATH" \
        "$REL_DIR/version.json" \
        "$REL_DIR/remote_config.json" \
        --clobber \
        --repo "$FINAL_REPO"
    else
      "$GH_BIN" release create "v${NEW_VER}" \
        "$ZIP_PATH" \
        "$REL_DIR/version.json" \
        "$REL_DIR/remote_config.json" \
        --repo "$FINAL_REPO" \
        --title "TNDP x FCXPVN x Multiplysound v${NEW_VER}" \
        --notes "${NOTES}"$'\n\n'"SHA-256: \`${SHA256}\`"
    fi
    echo "✓ Đã phát hành thành công! Mọi người dùng mở app sẽ tự nhận bản cập nhật v${NEW_VER}."
  else
    echo "⚠ Chưa cài GitHub CLI (gh). Bạn có thể kéo thả 3 file trong dist/release/ lên trang GitHub Releases v${NEW_VER}."
  fi
fi

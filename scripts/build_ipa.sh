#!/bin/bash
# 맥미니에서 AltStore 설치용 IPA 를 만든다 (사용자 결정 2027-01-02 「11」).
# .github/workflows/build-ipa.yml 의 「Archive」 · 「Package IPA」 와 같은 일 — 한쪽을 고치면 같이 고칠 것.
# 사용: scripts/build_ipa.sh <저장소 밖의 결과 폴더>
#   → <결과 폴더>/MoaPlusRecommend-<버전>-<빌드>-<커밋7>.ipa (iCloud 에 넣는 일은 하지 않는다)
set -euo pipefail
OUT="${1:?결과 폴더를 적어 주세요}"
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# 파일 이름의 커밋과 내용이 어긋나지 않게 한다.
if [ -n "$(git status --porcelain)" ]; then
  echo "오류: 커밋하지 않은 고침이 있습니다." >&2; exit 1
fi
COMMIT=$(git rev-parse --short=7 HEAD)
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
WORK=$(mktemp -d "$OUT/work-$COMMIT.XXXXXX")

nice -n 10 xcodebuild archive \
  -project MoaPlus.xcodeproj -scheme MoaPlus -configuration Release \
  -sdk iphoneos -destination "generic/platform=iOS" \
  -derivedDataPath "$OUT/DerivedData" -archivePath "$WORK/MoaPlus.xcarchive" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" -quiet

APP=$(find "$WORK/MoaPlus.xcarchive/Products/Applications" -maxdepth 1 -name "*.app" | head -n 1)
[ -n "$APP" ] || { echo "오류: .app 을 찾지 못했습니다." >&2; exit 1; }
EXT="$APP/PlugIns/MoaPlusKeyboard.appex"

# ad-hoc 서명으로 App Group 권한을 넣는다 — 없으면 앱과 키보드가 설정을 나눠 쓰지 못한다. 확장 먼저, 앱은 마지막.
codesign --force --sign - --entitlements MoaPlusKeyboard/MoaPlusKeyboard.entitlements "$EXT"
codesign --force --sign - --entitlements MoaPlus/MoaPlus.entitlements "$APP"

for bundle in "$APP" "$EXT"; do
  ENT=$(codesign -d --entitlements - --xml "$bundle" 2>/dev/null || true)
  [[ "$ENT" == *group.com.moaki.keyboard* ]] \
    || { echo "오류: $bundle 에 App Group 권한이 없습니다." >&2; exit 1; }
  NAME=$(/usr/libexec/PlistBuddy -c "Print :CFBundleDisplayName" "$bundle/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Print :CFBundleName" "$bundle/Info.plist")
  # AltStore 는 이 이름으로 App ID 를 등록한다 — 영문 · 숫자 · 공백만.
  [[ "$NAME" =~ ^[A-Za-z0-9\ ]+$ ]] \
    || { echo "오류: 이름 '$NAME' 에 App ID 로 쓸 수 없는 글자가 있습니다." >&2; exit 1; }
  [ -f "$bundle/ko.lproj/InfoPlist.strings" ] \
    || { echo "오류: $bundle 에 한국어 이름이 없습니다." >&2; exit 1; }
done

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Info.plist")
IPA="$OUT/MoaPlusRecommend-$VERSION-$BUILD-$COMMIT.ipa"
[ ! -e "$IPA" ] || { echo "오류: 이미 있습니다 — $IPA" >&2; exit 1; }
mkdir "$WORK/Payload"
cp -R "$APP" "$WORK/Payload/"
(cd "$WORK" && zip -qry "$IPA" Payload)
shasum -a 256 "$IPA"

# Xcodeのコマンドを使います。xcode-selectがXcodeを指していないときは、DEVELOPER_DIRで場所を指定します。
DERIVED := .build/xcode
XCODEBUILD := xcodebuild -scheme xreal-sdk-swift -derivedDataPath $(DERIVED) CODE_SIGNING_ALLOWED=NO
SITE := $(DERIVED)/Build/Products/Debug-iphoneos/XrealEye.doccarchive
# make sim-test で使うシミュレータの名前です。
SIMULATOR ?= iPhone 17

.PHONY: test sim-test check docs

# 模擬メガネを使う試験です。macOSで動きます。
test:
	swift test

# 同じ試験を、iOSシミュレータで動かします。
sim-test:
	$(XCODEBUILD) -destination 'platform=iOS Simulator,name=$(SIMULATOR)' test

# iOS向けにビルドできることを、署名なしで確かめます。
check:
	$(XCODEBUILD) -destination 'generic/platform=iOS' build

# 公開する文書のサイトを $(SITE) に作ります。公開には .github/workflows/docs.yml を使います。
docs:
	$(XCODEBUILD) -destination 'generic/platform=iOS' docbuild DOCC_HOSTING_BASE_PATH=xreal-sdk-swift OTHER_DOCC_FLAGS='--warnings-as-errors --experimental-transform-for-static-hosting-with-content'
	printf '%s\n' '<!doctype html>' '<html lang="ja">' '<meta charset="utf-8">' '<title>XrealEye</title>' '<meta http-equiv="refresh" content="0; url=documentation/xrealeye/">' '<p><a href="documentation/xrealeye/">XrealEyeの文書</a></p>' > $(SITE)/index.html
	rm -f $(SITE)/index/data.mdb $(SITE)/index/navigator.index $(SITE)/index/availability.index

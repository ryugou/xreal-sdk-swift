# Xcodeのコマンドを使います。xcode-selectがXcodeを指していないときは、DEVELOPER_DIRで場所を指定します。
DERIVED := .build/xcode
XCODEBUILD := xcodebuild -scheme xreal-sdk-swift -destination 'generic/platform=iOS' -derivedDataPath $(DERIVED) CODE_SIGNING_ALLOWED=NO
SITE := $(DERIVED)/Build/Products/Debug-iphoneos/XrealEye.doccarchive

.PHONY: test check docs

# 模擬メガネを使う試験です。macOSで動きます。
test:
	swift test

# iOS向けにビルドできることを、署名なしで確かめます。
check:
	$(XCODEBUILD) build

# 公開する文書のサイトを $(SITE) に作ります。公開の手順は CONTRIBUTING.md に記載しています。
docs:
	$(XCODEBUILD) docbuild DOCC_HOSTING_BASE_PATH=xreal-sdk-swift OTHER_DOCC_FLAGS='--warnings-as-errors --experimental-transform-for-static-hosting-with-content'
	printf '%s\n' '<!doctype html>' '<html lang="ja">' '<meta charset="utf-8">' '<title>XrealEye</title>' '<meta http-equiv="refresh" content="0; url=documentation/xrealeye/">' '<p><a href="documentation/xrealeye/">XrealEyeの文書</a></p>' > $(SITE)/index.html
	rm -f $(SITE)/index/data.mdb $(SITE)/index/navigator.index $(SITE)/index/availability.index
	touch $(SITE)/.nojekyll

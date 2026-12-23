# Xcodeのコマンドを使います。xcode-selectがXcodeを指していないときは、DEVELOPER_DIRで場所を指定します。
DERIVED := .build/xcode
XCODEBUILD := xcodebuild -scheme xreal-sdk-swift -derivedDataPath $(DERIVED) CODE_SIGNING_ALLOWED=NO
SITE := $(DERIVED)/Build/Products/Debug-iphoneos/XrealEye.doccarchive
# 公開する文書のサイトをまとめ、Releasesに添付するファイルです。
SITE_ARCHIVE := .build/XrealEye-docs.tar.gz
# make sim-test で使うシミュレータの名前です。
SIMULATOR ?= iPhone 17
# Appleが理由の申告を求めるAPIのうち、Swiftで使うものです。
# https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api
REASON_REQUIRED := systemUptime|mach_absolute_time|(creation|[A-Za-z]*[mM]odification)Date(Key)?|system(Free)?Size|volume[A-Za-z]*Capacity[A-Za-z]*|activeInputModes|UserDefaults|AppStorage|[fl]?stat|fstatat|f?statv?fs|f?getattrlist(at|bulk)?

.PHONY: test sim-test check docs

# 模擬メガネを使う試験です。macOSで動きます。
test:
	swift test

# 同じ試験を、iOSシミュレータで動かします。
sim-test:
	$(XCODEBUILD) -destination 'platform=iOS Simulator,name=$(SIMULATOR)' test

# 理由の申告が必要なAPIを使っていないことと、iOS向けにビルドできることを、署名なしで確かめます。
check:
	! grep -rnwE '$(REASON_REQUIRED)' Sources --include='*.swift'
	$(XCODEBUILD) -destination 'generic/platform=iOS' build

# 公開する文書のサイトを $(SITE) に作り、$(SITE_ARCHIVE) にまとめます。公開の手順は CONTRIBUTING.md に記載しています。
# SwiftUIのViewなどから引き継いだメンバーのページは作りません。
docs:
	$(XCODEBUILD) -destination 'generic/platform=iOS' docbuild DOCC_HOSTING_BASE_PATH=xreal-sdk-swift OTHER_SWIFT_FLAGS='$$(inherited) -Xfrontend -symbol-graph-skip-synthesized-members' OTHER_DOCC_FLAGS='--warnings-as-errors --experimental-transform-for-static-hosting-with-content'
	printf '%s\n' '<!doctype html>' '<html lang="ja">' '<meta charset="utf-8">' '<title>XrealEye</title>' '<meta http-equiv="refresh" content="0; url=documentation/xrealeye/">' '<p><a href="documentation/xrealeye/">XrealEyeの文書</a></p>' > $(SITE)/index.html
	rm -f $(SITE)/index/data.mdb $(SITE)/index/navigator.index $(SITE)/index/availability.index
	tar --no-xattrs --no-mac-metadata --no-fflags --uid 0 --gid 0 --numeric-owner -czf $(SITE_ARCHIVE) -C $(SITE) .

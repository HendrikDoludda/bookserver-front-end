# Each step ends by touching its own stamp, only once every command before
# it succeeded. A step that failed halfway (a full disk during tar, a broken
# link script) leaves no stamp, so the next build clears it and runs again
# instead of taking the partial output as up to date.
all: Frameworks/.extracted Frameworks/.linked

MPV_VARIANT=video-hdr
MPV_XCFRAMEWORKS_VERSION=v0.7.3-bookserver.1# https://github.com/HendrikDoludda/libmpv-darwin-build/releases/tag/v0.7.3-bookserver.1
MPV_XCFRAMEWORKS_SHA256SUM=f0ea3dee5600b47b8ca5e805412619d61a39b50f14bdf590843dc6f61d389d65

.cache/xcframeworks/libmpv-xcframeworks-${MPV_XCFRAMEWORKS_VERSION}-macos-universal-${MPV_VARIANT}.tar.gz:
	mkdir -p .cache/xcframeworks
	rm -f .cache/xcframeworks/*.tmp .cache/xcframeworks/*.tar.gz
	curl -L \
		https://github.com/HendrikDoludda/libmpv-darwin-build/releases/download/${MPV_XCFRAMEWORKS_VERSION}/libmpv-macos-universal-${MPV_VARIANT}.zip \
		-o .cache/xcframeworks/libmpv.zip.tmp
	shasum -a 256 -c <<< '${MPV_XCFRAMEWORKS_SHA256SUM}  .cache/xcframeworks/libmpv.zip.tmp'
	unzip -p .cache/xcframeworks/libmpv.zip.tmp '*-${MPV_VARIANT}.tar.gz' > .cache/xcframeworks/libmpv.tar.gz.tmp
	rm .cache/xcframeworks/libmpv.zip.tmp
	mv .cache/xcframeworks/libmpv.tar.gz.tmp .cache/xcframeworks/libmpv-xcframeworks-${MPV_XCFRAMEWORKS_VERSION}-macos-universal-${MPV_VARIANT}.tar.gz
	touch .cache/xcframeworks/libmpv-xcframeworks-${MPV_XCFRAMEWORKS_VERSION}-macos-universal-${MPV_VARIANT}.tar.gz

.cache/xcframeworks/libmpv-xcframeworks-macos-universal-${MPV_VARIANT}.tar.gz: .cache/xcframeworks/libmpv-xcframeworks-${MPV_XCFRAMEWORKS_VERSION}-macos-universal-${MPV_VARIANT}.tar.gz
	rm -f .cache/xcframeworks/libmpv-xcframeworks-macos-universal-${MPV_VARIANT}.tar.gz
	ln -s libmpv-xcframeworks-${MPV_XCFRAMEWORKS_VERSION}-macos-universal-${MPV_VARIANT}.tar.gz .cache/xcframeworks/libmpv-xcframeworks-macos-universal-${MPV_VARIANT}.tar.gz

Frameworks/.extracted: .cache/xcframeworks/libmpv-xcframeworks-macos-universal-${MPV_VARIANT}.tar.gz
	rm -rf Frameworks
	mkdir -p Frameworks
	tar -xvf .cache/xcframeworks/libmpv-xcframeworks-macos-universal-${MPV_VARIANT}.tar.gz --strip-components 1 -C Frameworks
	test -d Frameworks/Mpv.xcframework
	touch Frameworks/.extracted

Frameworks/.linked: Frameworks/.extracted
	rm -rf Frameworks/.symlinks Frameworks/.linked
	mkdir -p Frameworks/.symlinks/mpv
	sed -i '' 's/\r$$//g' create_framework_symlinks.sh # remove CRLF line terminator added by Flutter packaging (https://github.com/media-kit/media-kit/issues/338)
	sh create_framework_symlinks.sh Frameworks/Mpv.xcframework Frameworks/.symlinks/mpv
	touch Frameworks/.linked

.PHONY: clean
clean:
	rm -rf .cache
	rm -f ./Headers/mpv/*.h
	rm -rf ./Frameworks

# Bundled tool source and license notices

The tool archives come from the [scrcpy 5.1 release](https://github.com/Genymobile/scrcpy/releases/tag/v5.1). The exact archive names and SHA-256 values are in `tool/bundle_tools.dart`, taken from the upstream platform download documentation. The scrcpy binary and server come from the same release and are covered by the included Apache-2.0 license.

The ADB executables in those archives match the official Android Platform-Tools 37.0.4 binaries for each operating system before application signing. `ADB-NOTICE.txt` is the corresponding unmodified `NOTICE.txt` extracted from the [official Platform-Tools downloads](https://developer.android.com/tools/releases/platform-tools).

The release's [dependency build instructions](https://github.com/Genymobile/scrcpy/tree/v5.1/app/deps) pin the following sources. License texts accompany the packaged tools.

- [FFmpeg 9.1](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz), LGPL-2.1 or later as built by upstream.
- [SDL 3.4.22](https://github.com/libsdl-org/SDL/tree/release-3.4.22), zlib license.
- [libusb 1.0.30](https://github.com/libusb/libusb/tree/v1.0.30), LGPL-2.1 or later.
- [dav1d 1.5.5](https://downloads.videolan.org/pub/videolan/dav1d/1.5.5/dav1d-1.5.5.tar.xz), BSD-2-Clause.

The [upstream release scripts](https://github.com/Genymobile/scrcpy/tree/v5.1/release) show how the platform binaries were built. Before external distribution, complete the license review for the exact binaries and associated dependencies, including the source and relinking requirements of statically linked LGPL libraries, alongside the Android SDK redistribution terms.

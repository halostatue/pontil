# `pontil_platform` Changelog

## 2.0.0 / 2026-12-31

- Added `pontil/platform.cpu_count()` and `PlatformInfo.cpu_count`. These
  contain the number of logical CPUs available to the process as
  `Option(Int)`.

- Added definitions for `RiscV64`, `S390`, and `S390X` to the JavaScript FFI.
  These values would have triggered an exception with previous versions.

## 1.0.1 / 2026-05-03

- Added support for `NetBSD` as a detectable platform.

- Documentation and repo updates. The symlinks to the supporting tools have
  been removed from the directory and added as sidebar links to the root file
  in the generated documentation.

## 1.0.0 / 2026-04-22

Initial release of `pontil_platform`, extracted from `pontil` and portions
adapted from [DitherWither/platform][platform].

[platform]: https://github.com/DitherWither/platform

# Changelog

All notable changes to this fork of [jarcode-foss/glava](https://github.com/jarcode-foss/glava) are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Upstream releases up to `v1.6.3` (plus 90 later upstream commits, through `6fc0e32`) are not repeated here; see the upstream tags.

## [Unreleased]

## [1.7.0] - 2026-12-04

### Fixed
- Builds again with current GCC (verified on GCC 15): `glfft` includes the C and C++ headers it uses (`stdio.h`, `errno.h`, `<stdexcept>`, `<cstdint>`) instead of relying on transitive includes (upstream #162, #179, #213, #228).
- Linking `libglava.so` no longer fails with "multiple definition of glava_abort/glava_return" on GCC 10 and later: `glava.h` now declares them `extern` (upstream #255, #184, #193).

### Added
- `CLAUDE.md` with build, test and layout notes for this fork.
- `TODO.md` tracking known build breakage, cleanup and feature ideas.
- This changelog.

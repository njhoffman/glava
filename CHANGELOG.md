# Changelog

All notable changes to this fork of [jarcode-foss/glava](https://github.com/jarcode-foss/glava) are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Upstream releases up to `v1.6.3` (plus 90 later upstream commits, through `6fc0e32`) are not repeated here; see the upstream tags.

## [Unreleased]

## [1.7.1] - 2026-12-04

### Fixed
- The `time` shader uniform (`#request uniform "time" time`) now updates; it was bound as the screen size, so GL rejected it and it stayed at 0 (upstream #139).
- No crash on drivers without `GL_NV_texture_barrier`: the core GL 4.5 `glTextureBarrier` is used when available, and the barrier is skipped with a one-time warning when neither exists (upstream PR #143).
- `setswap` (vsync) now works on Mesa drivers (AMDGPU, Intel) that only expose `GLX_MESA_swap_control`; the swap extension is chosen from the GLX extension string, falling back to `GLX_SGI_swap_control` for non-zero intervals (upstream #144).
- A plain `meson setup` no longer fails when libobs is not installed; the OBS plugin is skipped with a message. `-Ddisable_obs=true` still turns it off explicitly (upstream #205).

## [1.7.0] - 2026-12-04

### Fixed
- Builds again with current GCC (verified on GCC 15): `glfft` includes the C and C++ headers it uses (`stdio.h`, `errno.h`, `<stdexcept>`, `<cstdint>`) instead of relying on transitive includes (upstream #162, #179, #213, #228).
- Linking `libglava.so` no longer fails with "multiple definition of glava_abort/glava_return" on GCC 10 and later: `glava.h` now declares them `extern` (upstream #255, #184, #193).

### Added
- `CLAUDE.md` with build, test and layout notes for this fork.
- `TODO.md` tracking known build breakage, cleanup and feature ideas.
- This changelog.

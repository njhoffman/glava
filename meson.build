project(
  'glava',
  'c',
  version: run_command('tools/version.sh', check: true).stdout().strip(),
  meson_version: '>= 0.56',
  default_options:['buildtype=release', 'strip=true', 'optimization=2'])

cc = meson.get_compiler('c')

if get_option('glad')
  if get_option('buildtype').startswith('debug')
    run_command('./glad_generate.sh', 'c-debug', check: true)
  else
    run_command('./glad_generate.sh', check: true)
  endif
endif

if get_option('buildtype').startswith('debug')
  add_project_arguments('-DGLAVA_DEBUG', language: 'c')
endif

# dl and m are separate libraries only on glibc
dl_dep = cc.find_library('dl', required: false)
glava_dependencies = [
  dependency('threads'),
  dependency('libpulse'),
  dl_dep,
  cc.find_library('m', required: false),
  dependency('x11'),
  dependency('xext'),
  dependency('xrandr')
]

if cc.get_id() == 'clang'
  add_project_arguments('-fblocks', language: 'c')
  glava_dependencies += cc.find_library('BlocksRuntime')
endif

# GCC nested functions (render.c's request handlers) whose address is taken need trampolines. On
# the stack they mark libglava.so as needing an executable stack, which hardened kernels refuse
# and glibc 2.41+ will not dlopen (the OBS plugin). GCC 14+ can put them on the heap instead.
if cc.get_id() == 'gcc' and cc.has_argument('-ftrampoline-impl=heap')
  add_project_arguments('-ftrampoline-impl=heap', language: 'c')
endif

# Install directories follow --prefix unless set: prefix /usr keeps /etc/xdg (meson's sysconfdir is
# /etc there), /usr/local gets /usr/local/etc/xdg. An absolute sysconfdir, datadir or libdir wins over
# the prefix, as meson's `/` does.
shader_dir = get_option('shader_install_dir')
if shader_dir == ''
  shader_dir = get_option('prefix') / get_option('sysconfdir') / 'xdg'
endif
glava_version = meson.project_version()
if glava_version == ''
  glava_version = 'unknown'
endif

if host_machine.system() == 'linux' or host_machine.system() == 'bsd'
  add_project_arguments('-DGLAVA_UNIX', language: 'c')
endif

# Note: the OSX install directives only exist for future platform support
if host_machine.system() == 'darwin'
  add_project_arguments('-DGLAVA_OSX', language: 'c')
  error('OSX targets are not supported, see issue #86.')
  # shader_dir = '/Library/glava/'
endif

if not get_option('glx') and not get_option('glfw')
  error('No window backend: -Dglx=false needs -Dglfw=true, or GLava cannot open a window')
endif

if get_option('glfw')
  add_project_arguments('-DGLAVA_GLFW', language: 'c')
  glava_dependencies += dependency('glfw3')
endif

if get_option('glx')
  add_project_arguments('-DGLAVA_GLX', language: 'c')
  glava_dependencies += dependency('xrender')
endif

if get_option('standalone')
  add_project_arguments('-DGLAVA_STANDALONE', language: 'c')
endif

resource_dir = get_option('resource_install_dir')
if resource_dir == ''
  resource_dir = get_option('prefix') / get_option('datadir') / 'glava'
endif
if get_option('standalone')
  resource_dir = '..'
endif

# GLAVA_VERSION: tools/version.sh on every build (git describe moves on with each commit); the configure-time
# version is the fallback
version_h = vcs_tag(
  command:  [meson.current_source_dir() / 'tools' / 'version.sh'],
  input:    'glava/version.h.in',
  output:   'version.h',
  fallback: glava_version)

add_project_arguments(
  '-DSHADER_INSTALL_PATH="' + shader_dir + '/glava"',
  '-DGLAVA_RESOURCE_PATH="' + resource_dir + '/resources"',
  language: 'c')

# Shell completion scripts, embedded for `glava --completion=SHELL` and installed
completion_files = files('completions/_glava', 'completions/glava.bash', 'completions/glava.fish')
completions_h = custom_target(
  'completions.h',
  output:  'completions.h',
  input:   ['tools/embed_completions.py'] + completion_files,
  command: [find_program('python3'), '@INPUT0@', '@OUTPUT@', '@INPUT1@', '@INPUT2@', '@INPUT3@'])

# libglava.so is private to glava (and its OBS plugin): it has no stable ABI, so it installs into
# libdir/glava, outside the loader's search path, with no header, and they find it through RUNPATH.
glava_libdir = get_option('libdir') / 'glava'
glava_rpath = get_option('prefix') / glava_libdir

libglava = shared_library(
  'glava',
  sources: files(
    'glava/autogain.c', 'glava/bands.c', 'glava/bench.c', 'glava/cli_info.c', 'glava/fifo.c', 'glava/glad.c', 'glava/glava.c',
    'glava/glfw_wcb.c', 'glava/glsl_ext.c', 'glava/glsl_version.c', 'glava/glsl_words.c', 'glava/glx_wcb.c',
    'glava/pulse_input.c', 'glava/render.c', 'glava/status.c', 'glava/xwin.c', 'glava/ximage.c')
    + [completions_h, version_h],
  dependencies: glava_dependencies,
  install:      true,
  install_dir:  glava_libdir,
  gnu_symbol_visibility: 'hidden')

glava_exe = executable(
  'glava',
  sources:   'glava-cli/cli.c',
  link_with: libglava,
  include_directories: include_directories('glava'),
  install:   true,
  install_rpath: glava_rpath,
  gnu_symbol_visibility: 'hidden')

# The OBS plugin: -Dobs=auto (the default) builds it when libobs is installed, enabled requires it,
# disabled skips it
obs_dep = dependency('libobs', required: get_option('obs'))
if obs_dep.found()
  obs_plugin_dir = get_option('obs_plugin_install_dir')
  if obs_plugin_dir == ''
    obs_plugin_dir = get_option('prefix') / get_option('libdir') / 'obs-plugins'
  endif
  shared_library(
    'glava-obs',
    install:     true,
    install_dir: obs_plugin_dir,
    install_rpath: glava_rpath,
    sources:     ['glava-obs/entry.c', 'glava-obs/options.c'],
    link_with:   libglava,
    dependencies: [
      dependency('threads'),
      dependency('gl'),
      dependency('x11'),
      obs_dep,
      dl_dep
    ],
    gnu_symbol_visibility: 'hidden')
elif get_option('obs').auto()
  message('libobs not found, not building the OBS plugin (glava-obs)')
endif

# the pixel-test module is for --run-tests, which only debug builds have: release installs leave it out
if get_option('buildtype').startswith('debug')
  install_subdir('shaders/glava', install_dir: shader_dir)
else
  install_subdir('shaders/glava', install_dir: shader_dir,
                 exclude_directories: ['test'], exclude_files: ['test_rc.glsl'])
endif

if not get_option('standalone')
  datadir = get_option('datadir')
  install_data('completions/_glava',      install_dir: datadir / 'zsh' / 'site-functions')
  install_data('completions/glava.bash',  install_dir: datadir / 'bash-completion' / 'completions',
               rename: 'glava')
  install_data('completions/glava.fish',  install_dir: datadir / 'fish' / 'vendor_completions.d')
  # the installed manual's FILES entries name this build's shader directory; the source says /etc/xdg/glava
  # (a /usr install)
  man_page = configure_file(input: 'docs/glava.1', output: 'glava.1',
    command: [find_program('python3'), '-c',
              'import re, sys; open(sys.argv[2], "w").write(re.sub(r"^(\\.IB? )/etc/xdg/glava", lambda m: m.group(1) + sys.argv[3], open(sys.argv[1]).read(), flags=re.M))',
              '@INPUT@', '@OUTPUT@', shader_dir / 'glava'])
  install_man(man_page)
  # the example presets, and the gallery that browses them: glava-gallery runs the scripts from datadir/glava/gallery
  install_subdir('presets', install_dir: datadir / 'glava')
  install_subdir('styles', install_dir: datadir / 'glava')
  gallery_dir = datadir / 'glava' / 'gallery'
  install_data('examples/gallery.sh', 'examples/gallery_help.sh', 'examples/gallery_data.py', 'examples/gallery_demo.py',
               'examples/gallery_editor.py', install_dir: gallery_dir, install_mode: 'rwxr-xr-x')
  install_data(
    configure_file(input: 'dist/glava-gallery.in', output: 'glava-gallery', configuration: configuration_data({
      'BINDIR':     get_option('prefix') / get_option('bindir'),
      'SHADERDIR':  shader_dir,
      'GALLERYDIR': get_option('prefix') / gallery_dir})),
    install_dir: get_option('bindir'), install_mode: 'rwxr-xr-x')
  # its man page and completions, printed by the script itself
  gallery_help = files('examples/gallery_help.sh')
  foreach page : [
      ['glava-gallery.1',    ['manpage', glava_version], get_option('mandir') / 'man1', 'glava-gallery.1'],
      ['_glava-gallery',     ['completion', 'zsh'],      datadir / 'zsh' / 'site-functions', '_glava-gallery'],
      ['glava-gallery.bash', ['completion', 'bash'],     datadir / 'bash-completion' / 'completions', 'glava-gallery']]
    install_data(
      configure_file(output: page[0], capture: true, command: [find_program('bash'), gallery_help] + page[1]),
      install_dir: page[2], rename: page[3])
  endforeach
endif
install_subdir('resources', install_dir: resource_dir)

# A systemd user unit and an XDG autostart entry that run glava on the desktop (glava -d). The unit goes where
# systemd looks for user units under this prefix, installed but not enabled; the autostart entry is an example
# in datadir/glava, to copy to ~/.config/autostart: in /etc/xdg/autostart it would start glava for every user.
# Both are generated in the build directory either way, for the tests.
session_conf = configuration_data({'BINDIR': get_option('prefix') / get_option('bindir')})
glava_service = configure_file(input: 'dist/glava.service.in', output: 'glava.service',
                               configuration: session_conf)
glava_autostart = configure_file(input: 'dist/glava-autostart.desktop.in', output: 'glava-autostart.desktop',
                                 configuration: session_conf)
if not get_option('standalone')
  install_data(glava_service,   install_dir: get_option('datadir') / 'systemd' / 'user')
  install_data(glava_autostart, install_dir: get_option('datadir') / 'glava', rename: 'glava.desktop')
endif

# FIFO audio backend tests (C, no window); also run by tests/units.bats for `just test`
fifo_test = executable('fifo_test',
  sources:      ['tests/fifo_test.c', 'glava/fifo.c', 'glava/status.c'],
  include_directories: include_directories('glava'),
  dependencies: dependency('threads'),
  install:      false)
# Timing-based: run alone, so other suites' load does not delay the reader thread
test('fifo', fifo_test, protocol: 'tap', timeout: 60, is_parallel: false)

# Shader #version handling (C, no GL)
glsl_version_test = executable('glsl_version_test',
  sources:      ['tests/glsl_version_test.c', 'glava/glsl_version.c'],
  include_directories: include_directories('glava'),
  install:      false)
test('glsl_version', glsl_version_test, protocol: 'tap')

# Settings with a word their #if does not know (C, no GL)
glsl_words_test = executable('glsl_words_test',
  sources:      ['tests/glsl_words_test.c', 'glava/glsl_words.c'],
  include_directories: include_directories('glava'),
  install:      false)
test('glsl_words', glsl_words_test, protocol: 'tap')

# Band levels and beat onsets behind the bass/mid/high/beat uniforms (C, no GL)
bands_test = executable('bands_test',
  sources:      ['tests/bands_test.c', 'glava/bands.c'],
  include_directories: include_directories('glava'),
  dependencies: cc.find_library('m', required: false),
  install:      false)
test('bands', bands_test, protocol: 'tap')

# The fallback for X images whose pixel format OpenGL cannot take (setopacity "xroot"; C, no display)
ximage_test = executable('ximage_test',
  sources:      ['tests/ximage_test.c', 'glava/ximage.c'],
  include_directories: include_directories('glava'),
  dependencies: dependency('x11'),
  install:      false)
test('ximage', ximage_test, protocol: 'tap')

# The OBS source's option check (C, no libobs: the plugin itself only builds with it)
obs_options_test = executable('obs_options_test',
  sources:      ['tests/obs_options_test.c', 'glava-obs/options.c'],
  include_directories: include_directories('glava-obs'),
  install:      false)
test('obs_options', obs_options_test, protocol: 'tap')

# setautogain's peak follower (C, no GL)
autogain_test = executable('autogain_test',
  sources:      ['tests/autogain_test.c', 'glava/autogain.c'],
  include_directories: include_directories('glava'),
  dependencies: cc.find_library('m', required: false),
  install:      false)
test('autogain', autogain_test, protocol: 'tap')

# --status-fd's JSON lines (C, no GL)
status_test = executable('status_test',
  sources:      ['tests/status_test.c', 'glava/status.c'],
  include_directories: include_directories('glava'),
  dependencies: dependency('threads'),
  install:      false)
test('status', status_test, protocol: 'tap')

# The shader preprocessor: colors, #request, #define, line numbers (C, no GL); --fuzz in tests/asan.bats
glsl_ext_test = executable('glsl_ext_test',
  sources:      ['tests/glsl_ext_test.c', 'glava/glsl_ext.c', 'glava/status.c'],
  include_directories: include_directories('glava'),
  dependencies: glava_dependencies,
  install:      false)
test('glsl_ext', glsl_ext_test, protocol: 'tap')

# CLI, completion and man page tests (bats); `meson test -C BUILD`
bats = find_program('bats', required: false)
if bats.found()
  # asan.bats is not here: it needs an AddressSanitizer build (just test-asan, tools/ci.sh asan)
  foreach suite : ['cli', 'help', 'completion', 'man', 'bench', 'render', 'units', 'make', 'pulse', 'session', 'examples', 'gallery', 'dist', 'packaging']
    test(suite, bats,
         args:    ['--tap', meson.current_source_dir() / 'tests' / suite + '.bats'],
         env:     ['GLAVA=' + glava_exe.full_path(), 'SRCDIR=' + meson.current_source_dir()],
         depends: glava_exe,
         protocol: 'tap',
         # render opens a display per test and grows with each one; slow runners need the headroom
         timeout: suite == 'render' ? 1800 : 300)
  endforeach
endif

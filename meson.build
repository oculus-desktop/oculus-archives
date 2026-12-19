project(
    'com.oculusdesktop.archives',
    'vala', 'c',
    version: '27.0',
    license: 'GPL-3.0-or-later',
    meson_version: '>= 1.1'
)

app_id = meson.project_name()

gnome = import('gnome')
i18n = import('i18n')
cc = meson.get_compiler('c')
valac = meson.get_compiler('vala')

core_deps = [
    dependency('glib-2.0', version: '>= 2.80'),
    dependency('gobject-2.0'),
    dependency('gio-2.0'),
    dependency('gio-unix-2.0'),
    dependency('libarchive'),
    dependency('json-glib-1.0'),
    valac.find_library('posix'),
    valac.find_library('archive-extra', dirs: meson.current_source_dir() / 'vapi')
]

add_project_arguments(
    '-D_GNU_SOURCE',
    '-DGETTEXT_PACKAGE="@0@"'.format(app_id),
    '-DG_LOG_DOMAIN="archives"',
    language: 'c'
)

subdir('src/core')
subdir('tests')

if get_option('app')
    subdir('data')
    subdir('src')
    subdir('po')

    gnome.post_install(
        glib_compile_schemas: true,
        gtk_update_icon_cache: true,
        update_desktop_database: true
    )
endif

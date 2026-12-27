app_sources = files(
    'Application.vala',
    'CompressDialog.vala',
    'FileEntry.vala',
    'JobRunner.vala',
    'LocationBar.vala',
    'MainWindow.vala',
    'MimeTypes.vala',
    'Portals.vala'
)
app_deps = [core_dep, dependency('gtk4', version: '>= 4.14'), dependency('granite-9'), dependency('marble-9', version: '>= 27.0')]

executable(
    app_id,
    'main.vala',
    app_sources,
    dependencies: app_deps,
    install: true
)

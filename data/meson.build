install_data(app_id + '.desktop', install_dir: get_option('datadir') / 'applications')
install_data(app_id + '.metainfo.xml', install_dir: get_option('datadir') / 'metainfo')

install_data(app_id + '.gschema.xml', install_dir: get_option('datadir') / 'glib-2.0' / 'schemas')

foreach size : ['16', '24', '32', '48', '64', '128']
    install_data(
        'icons' / size + '.svg',
        rename: app_id + '.svg',
        install_dir: get_option('datadir') / 'icons' / 'hicolor' / '@0@x@0@'.format(size) / 'apps'
    )
endforeach

# Right-click actions in Files. Flatpak exports them; Contractor grants the app what was clicked.
foreach action : ['extract-all', 'extract-to', 'compress-zip', 'compress-tar-xz', 'compress-tar-gz', 'compress-7z', 'compress-other']
    i18n.merge_file(
        input: app_id + '.' + action + '.contract',
        output: app_id + '.' + action + '.contract',
        type: 'desktop',
        po_dir: meson.project_source_root() / 'po',
        install: true,
        install_dir: get_option('datadir') / 'contractor'
    )
endforeach

desktop_file_validate = find_program('desktop-file-validate', required: false)
if desktop_file_validate.found()
    test('desktop file', desktop_file_validate, args: files(app_id + '.desktop'))
endif

appstreamcli = find_program('appstreamcli', required: false)
if appstreamcli.found()
    test('metainfo', appstreamcli, args: ['validate', '--no-net', files(app_id + '.metainfo.xml')])
endif

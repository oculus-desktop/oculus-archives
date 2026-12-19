core = static_library(
    'archives-core',
    'ArchiveFile.vala',
    'LibArchiveBackend.vala',
    'Paths.vala',
    'ProgramBackends.vala',
    'Terminal.vala',
    'Types.vala',
    'Writer.vala',
    dependencies: core_deps
)

core_dep = declare_dependency(
    link_with: core,
    include_directories: include_directories('.'),
    dependencies: core_deps
)

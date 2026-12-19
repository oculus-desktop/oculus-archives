/* What libarchive.vapi leaves out */
[CCode (cheader_filename = "archive.h,archive_entry.h")]
namespace ArchiveExtra {
    [CCode (cname = "archive_read_add_passphrase")]
    public int read_add_passphrase (Archive.Read archive, string passphrase);
    [CCode (cname = "archive_write_set_passphrase")]
    public int write_set_passphrase (Archive.Write archive, string passphrase);
    [CCode (cname = "archive_write_set_options")]
    public int write_set_options (Archive.Write archive, string options);
    [CCode (cname = "archive_read_set_options")]
    public int read_set_options (Archive.Read archive, string options);
    [CCode (cname = "archive_read_append_filter_program")]
    public int read_append_filter_program (Archive.Read archive, string command);
    [CCode (cname = "archive_write_add_filter_zstd")]
    public int write_add_filter_zstd (Archive.Write archive);
    [CCode (cname = "archive_write_add_filter_lz4")]
    public int write_add_filter_lz4 (Archive.Write archive);
    [CCode (cname = "archive_read_support_format_rar5")]
    public int read_support_format_rar5 (Archive.Read archive);
    [CCode (cname = "archive_entry_is_encrypted")]
    public int entry_is_encrypted (Archive.Entry entry);
    [CCode (cname = "archive_filter_bytes")]
    public int64 filter_bytes (Archive.Archive archive, int filter);
}

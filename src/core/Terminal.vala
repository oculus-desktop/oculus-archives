/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Runs a program on a terminal of its own, to answer its password prompt without putting it on a command line */
namespace Archives.Terminal {
    [CCode (cname = "posix_openpt", cheader_filename = "stdlib.h")]
    private extern int posix_openpt (int flags);
    [CCode (cname = "grantpt", cheader_filename = "stdlib.h")]
    private extern int grantpt (int fd);
    [CCode (cname = "unlockpt", cheader_filename = "stdlib.h")]
    private extern int unlockpt (int fd);
    [CCode (cname = "ptsname", cheader_filename = "stdlib.h")]
    private extern unowned string? ptsname (int fd);

    internal string run (string[] argv, Operation operation, string password, owned SevenZipBackend.LineFunc line)
        throws Error {
        var master = posix_openpt (Posix.O_RDWR | Posix.O_NOCTTY);
        if (master < 0 || grantpt (master) != 0 || unlockpt (master) != 0) {
            throw new ArchiveError.FAILED (_("Could not ask for the password"));
        }

        var slave = Posix.open (ptsname (master), Posix.O_RDWR | Posix.O_NOCTTY);
        var launcher = new SubprocessLauncher (SubprocessFlags.NONE);
        launcher.setenv ("LANG", "C.UTF-8", true);
        launcher.setenv ("LC_ALL", "C.UTF-8", true);
        launcher.take_stdin_fd (Posix.dup (slave));
        launcher.take_stdout_fd (Posix.dup (slave));
        launcher.take_stderr_fd (slave);

        // setsid --ctty makes the terminal on stdin the controlling one, which is where the prompt is read from
        string[] command = { "setsid", "--ctty", "--wait" };
        foreach (unowned var argument in argv) {
            command += argument;
        }

        var everything = new StringBuilder ();
        var current = new StringBuilder ();
        var answered = 0;
        try {
            var process = launcher.spawnv (command);
            // The launcher holds the slave side until it goes, and the read below ends only when all are closed
            launcher.close ();

            var buffer = new uint8[4096];
            while (true) {
                var count = Posix.read (master, buffer, buffer.length);
                if (count <= 0 || operation.cancellable.is_cancelled ()) {
                    break;
                }

                for (int i = 0; i < count; i++) {
                    var c = (char) buffer[i];
                    if (c == '\n') {
                        line (current.str);
                        everything.append (current.str).append_c ('\n');
                        current.truncate ();
                    } else if (c != '\r') {
                        current.append_c (c);
                    }
                }

                if ("Password" in current.str && current.str.has_suffix (": ")) {
                    // Asked a second time, the password was wrong
                    if (++answered > 1) {
                        break;
                    }

                    var reply = password + "\n";
                    Posix.write (master, reply, reply.length);
                    current.truncate ();
                }
            }

            if (answered > 1 || operation.cancellable.is_cancelled ()) {
                process.force_exit ();
            }

            process.wait ();
            operation.check_cancelled ();

            if (answered > 1 || (answered == 1 && !process.get_successful ())) {
                throw new ArchiveError.PASSWORD (_("The password is wrong"));
            }

            if (!process.get_successful ()) {
                throw new ArchiveError.FAILED (_("The archive is damaged or not supported"));
            }
        } finally {
            Posix.close (master);
        }

        return everything.str;
    }
}

% GITPREP(1) | User Manual

# NAME

gitprep - runs the GitPrep server or controls its daemon

# SYNOPSIS

**gitprep** \[*options*...\] \[*command*\] \[*options*...\]

# DESCRIPTION

**gitprep** controls the execution of a GitPrep server. It is able to run
the latter interactively, start, restart or stop it as a daemon and show its
status and log records.

To ease controlling multiple instances running concurrently on the same
computer using a single code installation, **gitprep** is aware of being
possibly invoked from a symbolic link to it, allowing each instance to
be isolated in its own directory holding the link and its target
configuration file.

# COMMANDS

The following commands are supported:

* `start` - Start GitPrep daemon

  If not already running, the GitPrep server is started as a daemon.

* `restart` - Restart GitPrep daemon

  Stops the running GitPrep server then starts it again as a daemon.

* `run` - Run GitPrep until stopped

  Runs the GitPrep server and waits for it to stop. The command does nothing
if the server is already running. The `-f` option is ignored.

* `stop` - Stop GitPrep

  Stop the gitprep server if currently running.

* `status` - Show GitPrep running status and log tails

  If the `-f` options is given, new log records are awaited and displayed as
they arrive, until interrupted.

  When no log file is configured, only the running status is displayed and
the `-f` option is ignored.

* `help` - Print help and exit.

If `command` is not specified, *help* is assumed when `-h` or `--help` option
is given, *status* for option `-f` else *start*.

# OPTIONS

* `-c`, `--config` \<*configuration file path*\>

  Specify configuration file

  If the `configuration file path` is relative, it is searched from
current directory, gitprep command directory and gitprep installation
directory in that order.

  If not specified, `configuration file path` defaults to environment
parameter *GITPREP_CONFIG* if any, or `gitprep.conf`.

* `-f`, `-follow`

  Show logs until interrupted.

  Within *start*, *restart*, *status* or no command at all, this shows the
status and last records of configured log files, displaying new log records
as they arrive until interrupted.

* `-h`, `--help`

  Print help and exit. Forces *help* command.

# ENVIRONMENT

*$GITPREP_CONFIG* - The default configuration file path.

# SEE ALSO

**gitprep.conf**(5)

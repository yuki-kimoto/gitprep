% GITPREP.CONF(5) | File Formats Manual

# NAME

gitprep.conf - configuration file for GitPrep

# DESCRIPTION

**gitprep.conf** defines various parameters controlling the behavior of
a GitPrep server. When needed, default values for parameters are preset by the
`gitprep.defaults` file stored in the server's code top directory.

The GitPrep server loads its configuration from **gitprep.conf** located in
the server's code top directory. Its is however possible to override this
by setting the environment variable *GITPREP_CONFIG* to the configuration
file path to use prior launching the server, effectively allowing multiple
GitPrep instances and/or alternate configurations (see the **gitprep**(1)
**-c** option for an easy handling of configuration alternatives).

# FORMAT

The file itself structures its data following the *.ini* format, with section
header lines given as `\[`*\<section name\>*`\]`, each of them followed by its
parameter definitions in the form *\<name\>*`=`*\<value\>*.

Comment lines beginning with `;` may be inserted anywhere between definitions.

Below is the list of sections with their associated parameters

## \[basic\]
* `secret`

  A secret passphrase to randomize several things.

  It is recommended to set it to your own choice: prepend (separating with
spaces) a new secret to the previous value to keep old ones valid. Also make
sure the configuration file is not world-readable.

* `site_url`

  This is an http/https URL allowing to access the server from "outside" (i.e.:
a public address). It is used to build absolute URLs such as links in e-mails
and pull request comments after a git push upon new branch creation.

  It can be set either to a listening URL or a reverse proxy URL linking to the
root of the gitprep service. The userinfo, query and fragment parts are ignored.

  If undefined, notifications are disabled.

* `ssh_port`

  If the git access to repositories is enabled on a non-standard ssh port
(not 22), define this value here. It will be used to form ssh:// URLS.

* `ssh_rep_url_base`

  This specifies the directory path to the parent of user's directories
containing the projects bare repositories to use in an ssh URL.
If not defined, it defaults to the subdirectory **rep** of absolute
`[paths] data` value.
It can however be overridden here to use a relative path from the git
user's home, for example. In that case, it should always begin with **/~**.

  If given, the value must begin with a leading **/**.

* `scp_url`

  Boolean value (0 or 1). If 1 and ssh port is unset, show scp-like
pseudo-URLs rather than true ssh:// URLS.

* `ssh_user`

  SSH user for git URLs. If not set, the ID of the running server is used.

* `git_bin`

  Git command absolute path. It can be used to override the default use of
  the `$PATH`-accessible `git` command.

* `tags_limit`

  An integer value limiting the number of git tags in lists.

* `authorized_keys_file`

  Path to the ssh `authorized_keys` file associated to the configured GitPrep
instance.  If relative, it is referenced from `$ENV{HOME}`.

* `hide_from_public`

  Boolean value. If 1, an anonymous user is not authorized to GitPrep.

* `show_emails`

  Boolean value. Show e-mail addresses in the public user profile.

* `log_level`

  Log level. Can be set to `trace`, `debug`, `info`, `warn`, `error` or `fatal`.

## \[paths\]

All path values in this section can be absolute or relative to the GitPrep
application home.

* `data`

  Data directory. Contains bare and work repository subdirectories  named `rep`
and `work` respectively.

* `database`

  Database file.

* `tmp`

  Directory for temporary storage.

* `lock`

  Directory for lock files. Can be read-only providing it already contains the
needed lock files (currently only `authorized_keys`.

* `mojo_log`

  Mojolicious log file.

* `access_log`

  Web access log file.

* `custom_templates`

  Directory for custom templates overriding those provided by GitPrep.

## \[admin\]
* `reset_password`

  Boolean value allowing to reset the administrator without being logged-in.

  When set, it is advised to restrict access to the minimum needed by tuning
`[hypnotoad] listen` and restore the previous configuration ASAP, once the
administrator password has been reset to something usable.

## \[hypnotoad\]
* `listen`

  List of comma-separated pseudo-URLs defining addresses accepting network
connections. URLs are of the form

  `\<scheme\>`**://**`\<address\>`**:**`\<port\>`\[`\<&-separated options\>`\]

  `scheme` can be **http** or **https**. In the case of `https`, `options` can
be specified as `option`=`value` pairs:

  * `cert`

   Path to the server certificate PEM file.

  * `key`

   Path to the server private key PEM file

  * `ca`

   Path to the trusted certification authority bundle PEM file. Usage is
user certificates validation.

* `pid_file`

   Path to a file that holds the Gitprep server process ID when running.

* `workers`

  Number of concurrent workers for that Gitprep server.

Please see the [Mojolicious hypnotoad](https://docs.mojolicious.org/Mojo/Server/Hypnotoad#SETTINGS)
documentation for more info.

## \[reverse_proxy\]
Legacy reverse proxy support. Do not use this section anymore.

* `on`

  Boolean value enabling legacy reverse proxy support.

* `path_depth`

  Integer value: set it to the number of proxy path components that lead to
the GitPrep-controlled path trailer.

## \[mail\]
This section defines general e-mail sending parameters for notifications.

* `from`

  "From" address of e-mails sent. This address should not accept incoming mails.

  If not set, e-mail notifications are disabled.

* `to`

  Dummy (i.e. no reply) visible recipient e-mail address.
Defaults to `undisclosed-recipients:;`.

## \[sendmail\]
* `sendmail`

  Absolute path of the `sendmail` program. If not set, the program is searched
in `$PATH`, `/usr/sbin` and `/usr/lib`).

## \[smtp\]
This section defines the various parameters needed for sending e-mail via
direct smtp connections to an smtp server.

* `hosts`

  List of space-separated smtp server FQDNs. Only the first listed is used in
the current implementation.

  If not set, e-mails are sent using `sendmail` rather than direct smtp
connections.

* `port`

  Listening port of the smtp server. Defaults to 25 (smtp) or 465 (smtps)
depending on the `[smtp] ssl` parameter setting.

* `sasl_username`

  Authentication user name, if required by the smtp server.

* `sasl_password`

  Server authentication password.

* `login_options`

  Connections to the smtp server are internally handled by
[curl](https://curl.se/libcurl/c/CURLOPT_LOGIN_OPTIONS.html) and it may
be needed to pass additional info to the latter.

  In particular, if the SASL EXTERNAL method is required by the server,
it must be explicitly enabled using this option set to `AUTH=EXTERNAL`.

  It may also be used to restrict authentication methods to a given set,
excluding unsafe methods, for example.

* `ssl`

  Defines how the secure connection must be negotiated: set to `ssl` for
an implicit SSL connection (smtps) or `starttls` for an explicit one.

  If not set, no secure connection is negotiated.

* `SSL_ca_file`

  Trusted authority certificates concatenated in a single PEM file, used
to validate a server certificate. If unset, the default bundle provided by
curl is used.

* `SSL_ca_path`

  As an alternative to `SSL_ca_file`, this holds the path of a trusted
authorities certificate directory. See curl's configured SSL backend
documentation for info about the structure of this directory.

* `SSL_crl_file`

  The path to a PEM-encoded file containing the trusted authorities certificate revocation lists.

* `SSL_cert_file`

  The path of a PEM file containing the SSL client certificate for secure
connection negotiation with the smtp server.

* `SSL_key_file`

  The path of a PEM file containg the private key associated with the client
certificate.

  Please take care of not letting this file world-readable.

* `SSL_cipher_list`

  Explicitly list acceptable ciphers for the secure connection. See
[curl's documentation](https://curl.se/libcurl/c/CURLOPT_SSL_CIPHER_LIST.html)
for more information.

* `SSL_ciphersuites`

  List of TLS 1.3 cipher suites acceptable for the secure connection. See
[curl's documentation](https://curl.se/libcurl/c/CURLOPT_TLS13_CIPHERS.html)
for more information.

* `SSL_verify_mode`

  A space-separated list of keywords defining how the smtp server certificate
is verified. Keywords are:

  * `SSL_VERIFY_PEER`

   Verifies the authenticity of the server's certificate.

  * `SSL_VERIFY_HOST`

   Verifies the identity of the server against its certificate.

# SEE ALSO

**gitprep**(1)

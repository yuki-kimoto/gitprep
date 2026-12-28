use 5.010001;
package Gitprep;

use Encode ();
# Fix CGI PATH_INFO encoding bug
eval { $ENV{PATH_INFO} = Encode::decode('UTF-8', $ENV{PATH_INFO}) };

use Mojo::Base 'Mojolicious';

use Carp 'croak';
use DBIx::Custom;
use Gitprep::API;
use Gitprep::Git;
use Gitprep::Manager;
use Gitprep::Repository;
use Gitprep::Jobs;
use Gitprep::Mail;
use Scalar::Util 'weaken';
use Validator::Custom;
use Time::Moment;
use Crypt::Mac::HMAC qw(hmac);
use MIME::Base64 qw(encode_base64 encode_base64url);
use File::Path qw(make_path);
use Mojo::EventEmitter;
use Mojo::File qw(path);
use Mojo::Home;
use Mojo::JSON qw(encode_json);

# Digest::SHA loading to Mojo::Util if not loaded
{
  package Mojo::Util;
  eval {require Digest::SHA; import Digest::SHA qw(sha1 sha1_hex)};
}

our $VERSION = 'v2.6.2';

our $user_re = qr/[a-zA-Z0-9_\-]+/;
our $project_re = qr/[a-zA-Z0-9_\-\.]+/;

has 'dbi';
has events => sub {Mojo::EventEmitter->new};
has 'git';
has 'jobs';
has 'mail';
has 'manager';
has 'vc';

use constant BUFFER_SIZE => 8192;

# Compare strings for equality in constant time.
sub hex_equal {
  my ($self, $s1, $s2) = @_;
  my @b1 = unpack('C*', $s1);
  my @b2 = unpack('C*', $s2);
  my $l1 = @b1;
  my $l2 = @b2;
  my $diff = $l1 ^ $l2;
  my $cb = $diff? \@b1: \@b2;
  for (my $i = 0; $i < $l1; $i++) {
    $diff |= $b1[$i] ^ $cb->[$i];
  }
  return $diff == 0;
}

# Sign argument with secret.
#
# Options:
#  alg     HMAC algorithm. Default is SHA256.
#  format  Output data format: base64url/base64/hex. Anything else is binary.
#          Default: base64url.
#  secret  HMAC secret key. Default is current Mojolicious secret.
sub sign {
  (my $self, my $data, @_) = (@_);
  my %args = (
    alg => 'SHA256',
    secret => $self->secrets->[0],
    format => 'base64url',
    (@_)
  );

  # Serialize structured data by converting to JSON.
  # This is consistent since Mojo JSON encoding sorts hash fields.
  $data = encode_json($data) if ref $data;

  # Compute signature.
  my $sign = hmac($args{alg}, $args{secret}, $data);

  # Convert to requested result format.
  $sign = encode_base64url($sign) if $args{format} eq 'base64url';
  $sign = encode_base64($sign, '') if $args{format} eq 'base64';
  $sign = uc(unpack 'H*', $sign) if $args{format} eq 'hex';

  return $sign;
}

sub verify {
  (my $self, my $signature, my $data, @_) = (@_);
  my %args = (
    secrets => $self->secrets,
    (@_)
  );

  # Verify signature, accepting current and previous secrets by default.
  my $ok = 0;   # Take care of timing attacks.
  for my $secret (@{$args{secrets}}) {
    $ok |= $self->hex_equal($signature,
                            $self->sign($data, (%args), secret => $secret));
  }
  return $ok;
}

sub make_abs_path {
  my ($self, $name) = (shift, shift);
  my %options = (
    section => 'paths',
    is_dir => '1',
    mode => 0777,
    (@_)
  );

  $self->config->{$options{section}} //= {};
  my $paths = $self->config->{$options{section}};
  my $value = $paths->{$name};
  my $path;
  if ($value) {
    $path = path($value);
    unless ($path->is_abs) {
      my $home = $options{home}? Mojo::Home->new($options{home}): $self->home;
      $path = $home->rel_file($value);
    }
    $paths->{$name} = $path;
    my $dir = $options{is_dir}? $path: $path->dirname;
    $dir->dirname->make_path;
    $dir->make_path({mode => $options{mode}});
  }
  return $path;
}

sub _http_authenticate {
  my ($c, $rep_info) = @_;

  # Request and check HTTP authentication.
  my $api = $c->gitprep_api;
  return $c->basic_auth("Git Area", sub {
    my ($auth_user_id, $auth_password) = @_;

    if (!defined $auth_user_id || !length $auth_user_id) {
      $c->app->log->warn("Authentication: User name is empty");
    }

    $auth_user_id = '' unless defined $auth_user_id;
    $auth_password = '' unless defined $auth_password;

    my $is_valid = ($rep_info->user eq $auth_user_id ||
      $api->is_collaborator($auth_user_id, $rep_info)) &&
      $api->check_user_and_password($auth_user_id, $auth_password);
    $c->stash('auth_user_id', $auth_user_id) if $is_valid;
    return $is_valid;
  });
}

sub startup {
  my $self = shift;

  # Default configuration.
  $self->plugin('INIConfig', {ext => 'defaults'});

  # Config file
  if ($ENV{GITPREP_CONFIG}) {
    $self->plugin('INIConfig', {file => $ENV{GITPREP_CONFIG}});
  }
  else {
    $self->plugin('INIConfig', {ext => 'conf'});
  }

  # Additional config file for developpers
  unless ($ENV{GITPREP_NO_MYCONFIG}) {
    my $my_conf_file = $self->home->rel_file('gitprep.my.conf');
    $self->plugin('INIConfig', {file => $my_conf_file}) if -f $my_conf_file;
  }

  my $conf = $self->config;
  $conf->{config_path} = $ENV{GITPREP_CONFIG};

  # Set-up secret passphrases.
  # Spacing is passphrase separator ==> cannot appear in a passphrase itself.
  # First passphrase is the active one, others are present to support
  #  backward compatibility (https://docs.mojolicious.org/Mojolicious#secrets).
  if ($conf->{basic}{secret}) {
    my $secrets = $conf->{basic}{secret};
    $secrets =~ s/^\s*(.*?)\s*$/$1/;
    $self->secrets([split /\s+/, $secrets]) if $secrets ne '';
  }

  # Configure paths.
  $self->make_abs_path('database', is_dir => 0);
  my $data_dir = $self->make_abs_path('data');
  $self->make_abs_path('tmp');
  $self->make_abs_path('lock');
  $self->make_abs_path('pid_file', section => 'hypnotoad', is_dir => 0);

  # Use legacy log options if defined.
  $conf->{paths}{mojo_log} = $conf->{basic}{mojo_log_file_path}
    if exists $conf->{basic}{mojo_log_file_path};
  $conf->{paths}{access_log} = $conf->{basic}{access_log_file_path}
    if exists $conf->{basic}{access_log_file_path};
  my $mojo_log = $self->make_abs_path('mojo_log', is_dir => 0);
  my $access_log = $self->make_abs_path('access_log', is_dir => 0);

  # Custom templates.
  $conf->{paths}{custom_templates} = $conf->{templates}{custom_template_folder}
    if exists $conf->{templates}{custom_template_folder};
  my $custom_templates = $self->make_abs_path('custom_templates');

  # Configure Repository package.
  make_path("$data_dir/rep");
  make_path("$data_dir/work");
  Gitprep::Repository->home("$data_dir/rep");
  Gitprep::Repository::Work->home("$data_dir/work");

  # Configure logging.
  $self->log(Mojo::Log->new(path => "$mojo_log",
                            level => $conf->{basic}{log_level}));
  $self->plugin(AccessLog => log => "$access_log") if $access_log;

  # Listen
  my $listen = $conf->{hypnotoad}{listen};
  $listen = [split /,/, $listen] unless ref $listen eq 'ARRAY';
  $conf->{hypnotoad}{listen} = $listen;

  # Site URL.
  my $site_url = $conf->{basic}{site_url};
  if (defined $site_url) {
    $site_url = Mojo::URL->new($site_url);
    $site_url->userinfo(undef)->query(undef)->fragment(undef);
    $site_url->scheme('http') unless $site_url->scheme;
    $site_url->path->trailing_slash(1);
  }
  $self->{site_url} = $site_url;

  # Custom templates.
  if ($custom_templates) {
    die "$custom_templates folder not found or not writable! Giving up ..." unless -d $custom_templates && -w $custom_templates;
    unshift(@{$self->renderer->paths}, $custom_templates);
  }

  # Git
  my $git = Gitprep::Git->new;
  $git->app($self);
  weaken $git->{app};
  my $git_bin = $conf->{basic}{git_bin} || $git->search_bin;
  if (!$git_bin || ! -e $git_bin) {
    $git_bin ||= '';
    my $error = "Can't detect or found git command ($git_bin)."
      . " set git_bin in gitprep.conf";
    $self->log->error($error);
    croak $error;
  }
  $git->bin($git_bin);

  # Repository Manager
  my $manager = Gitprep::Manager->new;
  $manager->app($self);
  weaken $manager->{app};
  $self->manager($manager);

  # Asynchronous job handler.
  my $jobs = Gitprep::Jobs->new;
  $jobs->app($self);
  weaken $jobs->{app};
  $self->jobs($jobs);

  # Mail queue.
  my $mail = Gitprep::Mail->new;
  $mail->app($self);
  weaken $mail->{app};
  $self->mail($mail);

  # authorized_keys file
  my $authorized_keys_file = $self->make_abs_path('authorized_keys_file',
    section => 'basic', home => $ENV{HOME}, mode => 0700, is_dir => 0);
  if (-f $authorized_keys_file) {
    $self->manager->authorized_keys_file($authorized_keys_file);
  }
  else {
    $self->app->log->warn(qq/Config "authorized_keys_file" can't be detected/);
  }

  $self->git($git);

  # DBI
  my $db_file = $conf->{paths}{database};
  my $dbi = DBIx::Custom->connect(
    dsn => "dbi:SQLite:database=$db_file",
    connector => 1,
    option => {sqlite_unicode => 1, sqlite_use_immediate_transaction => 1}
  );
  $self->dbi($dbi);

  # Database file permision
  if (my $user_id = $conf->{hypnotoad}{user}) {
    my $uid = (getpwnam $user_id)[2];
    chown $uid, -1, $db_file;
  }
  if (my $group = $conf->{hypnotoad}{group}) {
    my $gid = (getgrnam $group)[2];
    chown -1, $gid, $db_file;
  }

  # Model
  my $models = [
    {
      table => 'user',
      primary_key => 'row_id'
    },
    {
      table => 'ssh_public_key',
      primary_key => 'row_id',
      join => [
        'left join user on ssh_public_key.user = user.row_id'
      ]
    },
    {
      table => 'project',
      primary_key => 'row_id',
      join => [
        'left join user on project.user = user.row_id'
      ]
    },
    {
      table => 'collaboration',
      primary_key => 'row_id',
      join => [
        'left join user on collaboration.user = user.row_id',
        'left join project on collaboration.project = project.row_id',
      ]
    },
    {
      table => 'issue',
      join => [
        'left join project on issue.project = project.row_id',
        'left join user as project__user on project.user = project__user.row_id',
        'left join pull_request on issue.pull_request = pull_request.row_id',
        'left join user as open_user on issue.open_user = open_user.row_id',
        'left join project as pull_request__base_project on pull_request.base_project = pull_request__base_project.row_id',
        'left join user as pull_request__base_project__user'
          . ' on pull_request__base_project.user = pull_request__base_project__user.row_id',
        'left join project as pull_request__target_project on pull_request.target_project = pull_request__target_project.row_id',
        'left join user as pull_request__target_project__user'
          . ' on pull_request__target_project.user = pull_request__target_project__user.row_id'

      ]
    },
    {
      table => 'issue_message',
      primary_key => 'row_id',
      join => [
        'left join user on issue_message.user = user.row_id',
        'left join issue on issue_message.issue = issue.row_id'
      ]
    },
    {
      table => 'pull_request',
      primary_key => 'row_id',
      join => [
        'left join user as open_user on pull_request.open_user = open_user.row_id',
        'left join project as base_project on pull_request.base_project = base_project.row_id',
        'left join user as base_project__user'
          . ' on base_project.user = base_project__user.row_id',
        'left join project as target_project on pull_request.target_project = target_project.row_id',
        'left join user as pull_request__target_project__user'
          . ' on target_project.user = target_project__user.row_id'
      ]
    },
    {
      table => 'label',
      primary_key => 'row_id',
      join => [
        'left join project on label.project = project.row_id',
        'left join user as project__user on project.user = project__user.row_id'
      ]
    },
    {
      table => 'issue_label',
      primary_key => 'row_id',
      join => [
        'left join label on issue_label.label = label.row_id'
      ]
    },
    {
      table => 'subscription',
      primary_key => 'row_id',
      join => [
        'left join issue as subscription__issue on subscription.issue = subscription__issue.row_id',
        'left join user as subscription__user on subscription.user = subscription__user.row_id'
      ]
    },
    {
      table => 'watch',
      primary_key => 'row_id',
      join => [
        'left join user as watch__user on watch.user = watch__user.row_id',
        'left join project as watch__project on watch.project = watch__project.row_id'
      ]
    },
    {
      table => 'ruleset',
      primary_key => 'row_id',
      join => [
        'left join project on ruleset.project = project.row_id'
      ]
    },
    {
      table => 'ruleset_selector',
      primary_key => 'row_id',
      join => [
        'left join ruleset on ruleset_selector.ruleset = ruleset.row_id'
      ]
    }
  ];
  $dbi->create_model($_) for @$models;

  # Validator
  my $validate_user_name = sub {
    my $value = shift;

    return ($value || '') =~ /^$user_re$/;
  };

  my $validate_project_name = sub {
    my $value = shift;
    return 0 unless defined $value;
    return 0 if length($value) > 250;
    return 0 if $value eq '.' || $value eq '..' || $value =~ /\.wiki$/;
    return ($value || '') =~ /$project_re$/;
  };

  my $validate_branch_name = sub {
    my $value = shift;
    return 0 unless defined $value;
    return 0 if $value =~ /^-/;
    foreach my $component (split '/', $value, -1) {
      return 0 if length($component) > 250;
      return 0 if $component =~ /^@?$/;
      return 0 if $component =~ /^\./;
      return 0 if $component =~ /\.(?:lock)?$/;
      return 0 if $component =~ /\.\.|@\{|[?*[\\ ~^:\x00-\x1F\x7F]/;
    }
    return 1;
  };

  my $vc = Validator::Custom->new;
  $self->vc($vc);
  $vc->register_constraint(
    user_name => $validate_user_name,
    project_name => $validate_project_name,
    branch_name => $validate_branch_name
  );

  $vc->add_check(user_name => sub {
    my ($vc, $value) = @_;
    return $validate_user_name->($value);
  });

  $vc->add_check(project_name => sub {
    my ($vc, $value) = @_;
    return $validate_project_name->($value);
  });

  $vc->add_check(branch_name => sub {
    my ($vc, $value) = @_;
    return $validate_branch_name->($value);
  });

  # Basic auth plugin
  $self->plugin('BasicAuth');

  {
    my $r = $self->routes;

    # DBViewer(only development)
    # /dbviewer
    if ($self->mode eq 'development') {
      eval {
        $self->plugin(
          'DBViewer',
          dsn => "dbi:SQLite:database=$db_file"
        );
      };
    }

    # URL routing.
    {
      my $r = $r->under(sub {
        my $self = shift;

        my $api = $self->gitprep_api;

        # Authentication
        {
          my $path = $self->req->url->path->parts->[0] || '';
          my $repo = $self->req->url->path->parts->[1] || '';
          my $hide_from_public = $conf->{basic}{hide_from_public};
          my $request_login = 0;

          my $service = $self->param('service');

          # repositories need login?
          if ($hide_from_public)
          {
            $request_login = 1;

            if ($api->logged_in) {
              $request_login = 0;
            }

            if ($path eq '_login' && !$api->logged_in_as_admin) {
              $request_login = 0;
            }

            # if the repo ends with .git, don't request_login, but go on to /<#project>.git
            if ($repo =~ /\.git$/) {
              $request_login = 0;
            }
          }

          # Admin
          if ($path eq '_admin' && !$api->logged_in_as_admin) {
            $request_login = 1;
          }

          if ($request_login == 1 && $path ne 'reset-password') {
            $self->redirect_to('/_login');
            return;
          }
        }

        return 1;
      });

      # Auto routes
      $self->plugin('AutoRoute', route => $r);

      # Custom routes
      {
        # User
        my $r = $r->any('/:user');
        {
          # Early user existence check
          $r->under(sub {
            my $self = shift;
            my $user_id = $self->param('user');
            return 1 if $self->app->manager->user_exists($user_id);
            $self->reply->not_found;
          });

          # Home
          $r->get('/' => [format => 0] => sub { shift->render_maybe('/user') });

          # Settings
          $r->any('/_settings' => sub { shift->render_maybe('/user-settings') });

          # SSH keys
          $r->any('/_settings/ssh' => sub { shift->render_maybe('/user-settings/ssh') });
        }

        # Smart HTTP
        {
          my $r = $r->any('/<#project>.git');

          {
            my $r = $r->under(sub {
              my $self = shift;

              my $api = $self->gitprep_api;
              my $user_id = $self->param('user');
              my $project_id = $self->param('project');
              my $rep_info = Gitprep::Repository->maybe_wiki($user_id,
                $project_id);
              $self->log->info("user: $user_id project $project_id");

              # Check existence and access permission.
              my $service = $self->param('service') || '';
              my $errcode = $api->project_access_error($rep_info);
              $errcode = 404 unless $errcode || -d $rep_info->root;
              $errcode = 401 if !$errcode && ($service eq 'git-receive-pack' ||
                defined($self->req->url->to_abs->userinfo));
              return 1 unless $errcode;
              return _http_authenticate($self, $rep_info)
                if $errcode == 401 || $errcode == 403;
              $self->reply->not_found;
              return 0;
            });

            # /
            $r->get('/')->to(cb => sub {
              my $self = shift;
              my $rep_info = Gitprep::Repository->maybe_wiki($self->param('user'), $self->param('project'));
              $self->redirect_to($rep_info->url);
            });

            # /info/refs
            $r->get('/info/refs' => sub {
                shift->render_maybe('smart-http/info-refs')
            });

            # /git-upload-pack or /git-receive-pack
            $r->any(
                '/git-:service'
                    => [service => qr/(?:upload-pack|receive-pack)/]
                    => sub {
                         my $self = shift;
	                 my $rep_info = Gitprep::Repository->maybe_wiki($self->param('user'), $self->param('project'));
                         if ($self->param('service') ne 'receive-pack' ||
                             _http_authenticate($self, $rep_info)) {
                           $self->render_maybe('smart-http/service');
                         }
                       }
            );

            # Static file
            $r->get('/<*Path>' => sub { shift->render_maybe('smart-http/static') });
          }
        }

        # Project
        {
          my $r = $r->any('/#project');

          {
            my $r = $r->under(sub {
              my $self = shift;

              my $user_id = $self->param('user');
              my $project_id = $self->param('project');
              my $rep_info = Gitprep::Repository->new($user_id, $project_id);

              # API
              my $api = $self->gitprep_api;

              # Check existence and access permission.
              my $errcode = $api->project_access_error($rep_info);
              return 1 unless $errcode;
              if ($errcode == 404) {
                $self->reply->not_found;
              }
              elsif ($errcode == 403) {
                $self->render('/private', repo => "$user_id/$project_id");
              }
              else {
                html_forbidden(message => 'Please login first');
              }
              return 0;
            });

            # Home
            $r->get('/' => sub { shift->render_maybe('/tree') });

            # Issue
            $r->get('/issues' => sub { shift->render_maybe('/issues') })->to(tab => 'issues');

            # New issue
            $r->any('/issues/new' => sub { shift->render_maybe('/issues/new') })->to(tab => 'issues');
            $r->any('/issues/<number:num>' => sub { shift->render_maybe('/issue') })->to(tab => 'issues');

            # Labels
            $r->any('/labels' => sub { shift->render_maybe('/labels') })->to(tab => 'issues');

            # Pull requests
            $r->get('/pulls' => sub { shift->render_maybe('/issues', pulls => 1) })->to(tab => 'pulls');

            # Pull request
            $r->get('/pull/<number:num>.patch' => sub { shift->render_maybe('/issue') })->to(tab => 'pulls', patch => 1);
            $r->any('/pull/<number:num>' => sub { shift->render_maybe('/issue') })->to(tab => 'pulls');
            $r->any('/pull/<number:num>/:activetab' => [
              activetab => ['commits', 'files', 'contributors']
            ])->to(tab => 'pulls', cb => sub {
              shift->render_maybe('/issue')
            });

            # Alias for compare
            $r->get('/pull/new' => sub {
              my $self = shift;
              my $user_id = $self->param('user');
              my $project_id = $self->param('project');
              $self->redirect_to("/$user_id/$project_id/compare");
            });
            $r->get('/pull/new/*args' => sub {
              my $self = shift;
              my $user_id = $self->param('user');
              my $project_id = $self->param('project');
              my $args = $self->param('args');
              $self->redirect_to("/$user_id/$project_id/compare/$args");
            });

            # Wiki
            {
              my $r = $r->any('/wiki' => sub { shift->render_maybe('/wiki') })->to(tab => 'wiki');

              # Wiki top page
              $r->any('/');

              # Create page
              $r->any('/_new')->to(new => 1);

              # Show pages
              $r->any('/_pages')->to('list-pages' => 1);

              # Commits
              $r->get('/commits/*rev_file' => sub { shift->render_maybe('/commits') });

              # Commit
              $r->get('/commit/*diff' => sub { shift->render_maybe('/commit') });

              # Tree
              $r->get('/tree/*rev_dir' => sub { shift->render_maybe('/tree') });

              # Blob
              $r->get('/blob/*rev_file' => sub { shift->render_maybe('/blob') });

              # Raw
              $r->get('/raw/*rev_file' => sub { shift->render_maybe('/raw') });

              # Blame
              $r->get('/blame/*rev_file' => sub { shift->render_maybe('/blame') });

              # Diff folding
              $r->post('/api/fold/*rev_file' => sub { shift->render_maybe('/api/diff_fold'); });

              # Edit wiki page
              $r->any('/*title/_edit')->to(edit => 1);

              # Show wiki page
              $r->any('/*title');
            }

            # Commit
            $r->get('/commit/*diff' => sub { shift->render_maybe('/commit') });

            # Commits
            $r->get('/commits/*rev_file' => sub { shift->render_maybe('/commits') });

            # Branches
            $r->any('/branches' => sub { shift->render_maybe('/branches') });

            # Tags
            $r->get('/tags' => sub { shift->render_maybe('/tags') });

            # Tree
            $r->get('/tree/*rev_dir' => sub { shift->render_maybe('/tree') });

            # Blob
            $r->get('/blob/*rev_file' => sub { shift->render_maybe('/blob') });

            # Sub module
            $r->get('/submodule/*rev_file' => sub { shift->render_maybe('/submodule') });

            # Raw
            $r->get('/raw/*rev_file' => sub { shift->render_maybe('/raw') });

            # Blame
            $r->get('/blame/*rev_file' => sub { shift->render_maybe('/blame') });

            # Archive
            $r->get('/archive/<*rev>.tar.gz' => sub { shift->render_maybe('/archive') })->to(archive_type => 'tar');
            $r->get('/archive/<*rev>.zip' => sub { shift->render_maybe('/archive') })->to(archive_type => 'zip' );

            # Compare
            $r->any('/compare' => sub { shift->render_maybe('/compare') });
            $r->any(
              '/compare/<:rev1>...<:rev2>'
              => [rev1 => qr/[^\.]+/, rev2 => qr/[^\.]+/]
              => sub { shift->render_maybe('/compare') }
            );
            $r->any('/compare/<:rev2>' => sub { shift->render_maybe('/compare') });

            # Settings
            {
              my $r = $r->any('/settings')->to(tab => 'settings');

              # Settings
              $r->any('/' => sub { shift->render_maybe('/settings') });

              # Collaboration
              $r->any('/collaboration' => sub { shift->render_maybe('/settings/collaboration') });

              # Branches
              $r->any('branches' => sub {
                shift->render_maybe(template =>'/settings/rulesets',
                                    target => 'branch');
               });

              # Tags
              $r->any('tags' => sub {
                shift->render_maybe(template =>'/settings/rulesets',
                                    target => 'tag');
               });

              # Branch and tag ruleset.
              $r->any('rules/<number:num>' => sub {
                shift->render_maybe(template =>'/settings/ruleset');
              });
              $r->any('rules/new' => sub {
                my $self = shift;
                $self->param('number', '');
                $self->render_maybe(template =>'/settings/ruleset');
              });
            }

            # Fork
            $r->any('/fork' => sub { shift->render_maybe('/fork') });

            # Forks
            $r->any('/forks' => sub { shift->render_maybe('/forks') })->to(tab => 'graph');

            # Network
            {
              my $r = $r->any('/network')->to(tab => 'graph');

              # Network
              $r->get('/' => sub { shift->render_maybe('/network') });

              # Network members
              $r->get('/members' => sub { shift->render_maybe('/forks', treeview => 1) });

              # Network Graph
              $r->get('/graph/<*rev1>...<*rev2_abs>' => sub { shift->render_maybe('/network/graph') });
            }

            # Import branch
            $r->any('/import-branch/:remote_user/:remote_project' => sub { shift->render_maybe('/import-branch') });

            # Get branches and tags
            $r->get('/api/revs' => sub { shift->render_maybe('/api/revs') });

            # Subscription button.
            $r->get('/api/subscribe/:issue/:reason' => sub {
              my $self = shift;
              $self->render_maybe(template => '/api/subscribe',
                                  issue => $self->param('issue'),
                                  reason => $self->param('reason'));
            });

            # Watch button.
            $r->get('/api/watch/:state' => sub {
              my $self = shift;
              $self->render_maybe(template => '/api/watch',
                                  state => $self->param('state'));
            });

            # Diff folding.
            $r->post('/api/fold/*rev_file' => sub { shift->render_maybe('/api/diff_fold'); });
          }
        }
      }

      # Camo proxy.
      $r->get('/_camo/:sign/:target' => sub { shift->render_maybe('/camo') });
    }
  }

  # Helpers
  # API
  $self->helper(gitprep_api => sub { Gitprep::API->new(shift) });
  # Forbidden
  $self->helper(html_forbidden => sub {
    my $c = shift;
    my %args = (
      status => 403,
      (@_)
    );
    $c->render('/include/error_page', %args);
  });
  # Check CSRF token.
  $self->helper(csrf_error => sub {
    my $c = shift;
    return 0 if $c->app->{no_csrf_error};       # When testing.
    my $v = $c->validation;
    return 0 unless $v->csrf_protect->has_error('csrf_token');
    $c->html_forbidden(message => 'Bad CSRF token');
    return 1;
  });

  $self->hook(before_dispatch => sub {
    my $c = shift;
    if (($c->req->headers->header('X-Forwarded-Proto') || '') eq 'https') {
      $c->req->url->base->scheme('https');
    }
    elsif ($c->req->headers->header('X-Forwarded-HTTPS')) {
      # Set scheme to https when X-Forwarded-HTTPS header is specified.
      # This is for backward compatibility only. Now X-Forwarded-Proto is
      # used for this purpose.
      $c->req->url->base->scheme('https');
      $c->app->log->warn("X-Forwarded-HTTPS header is DEPRECATED! use X-Forwarded-Proto instead.");
    }
  });

  $self->hook(before_routes => sub {
    # Add a child death event to the application.
    # This has to be done as a hook since the prefork server uses the signal at
    #  startup.
    $SIG{CHLD} = sub {
      local ($!, $?);           # Protect interrupted waitpid.
      $self->events->emit('child_death');
    };
  });

  # Set auto_decompress for Smart HTTP
  # HTTP request body of /smart-http/service is compressed.
  # If auto_decompress is not set, Smart HTTP fail.
  $self->hook('after_build_tx' => sub {
    my ($tx, $app) = @_;

    $tx->req->content->auto_decompress(1);
  });

  # Change server name in response headers.
  $self->hook(after_dispatch => sub {
    shift->res->headers->server("GitPrep/$VERSION");
  });

  # Reverse proxy support
  $self->plugin('RequestBase');
  my $reverse_proxy_on = $conf->{reverse_proxy}{on};
  my $path_depth = $conf->{reverse_proxy}{path_depth};
  if ($reverse_proxy_on) {
    $ENV{MOJO_REVERSE_PROXY} = 1;
    if ($path_depth) {
      $self->hook('before_dispatch' => sub {
        my $self = shift;
        for (1 .. $path_depth) {
          my $prefix = shift @{$self->req->url->path->parts};
          push @{$self->req->url->base->path->parts}, $prefix;
        }
      });
    }
  }

  # Smart HTTP Buffer size
  $ENV{GITPREP_SMART_HTTP_BUFFER_SIZE} ||= 16384;

  # Configure email sender.
  $self->mail->configure($conf);
}

1;

use Test::More 'no_plan';
use strict;
use warnings;

use FindBin;
use utf8;
use lib "$FindBin::Bin/../lib";
#use lib "$FindBin::Bin/../extlib/lib/perl5";
use File::Path 'rmtree';
use Encode qw/encode decode/;
use Mojo::Server;

use Test::Mojo;

# Data directory
my $data_dir = "$FindBin::Bin/user";

# Test DB
my $db_file = "$data_dir/gitprep.db";

# Create database.
system("$FindBin::Bin/../setup_database", $db_file) == 0
  or die "Can't setup $db_file";

# Populate test configuration file.
my $config_file = "$data_dir/config";
my $ini = "$FindBin::Bin/../script/ini";
if (system($ini, '--set', $config_file, 'paths', 'data', $data_dir) ||
    system($ini, '--set', $config_file, 'paths', 'database', $db_file)) {
  die "Cannot preset configuration file $config_file";
}

# Test Repository home
my $rep_home = "$data_dir/rep";

$ENV{GITPREP_CONFIG} = $config_file;
$ENV{GITPREP_NO_MYCONFIG} = 1;

use Gitprep;

my $git_bin = 'git';

sub post_ok {
  my $t = shift;
  my $app = $t->app;
  $app->{no_csrf_error} = 0;
  $t->post_ok(@_);
  $t->content_like(qr/Bad CSRF token/, 'CSRF');
  $app->{no_csrf_error} = 1;
  $t->post_ok(@_);
  $app->{no_csrf_error} = 0;
  return $t;
}

note 'Start page';
{
  unlink $db_file;

  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");
  $git_bin = $app->git->bin;

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  # Redirect to _start page
  $t->get_ok('/');
  $t->content_like(qr/Create Admin User/);

  # Page access
  $t->get_ok('/_start');
  $t->content_like(qr/Create Admin User/);

  # Password is empty
  post_ok($t, '/_start?op=create', form => {password => ''});
  $t->content_like(qr/Password is empty/);

  # Password contains invalid character
  post_ok($t, '/_start?op=create', form => {password => "\t"});
  $t->content_like(qr/Password contains invalid character/);

  # Both passwords mismatch
  post_ok($t, '/_start?op=create', form => {password => 'a', password2 => 'b'});
  $t->content_like(qr/Both passwords/);

  # Create admin user
  post_ok($t, '/_start?op=create', form => {password => 'a', password2 => 'a'});
  $t->content_like(qr/Login page/);

  # Admin user already exists (Redirect to top page)
  post_ok($t, '/_start?op=create', form => {password => 'a', password2 => 'a'});
  $t->content_like(qr/Users/);
}

note 'Admin page';
{
  unlink $db_file;

  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  # Create admin user
  post_ok($t, '/_start?op=create', form => {password => 'a', password2 => 'a'});
  $t->content_like(qr/Login page/);

  # Page access
  $t->get_ok('/_login');
  $t->content_like(qr/Login page/);

  # Login fail
  post_ok($t, '/_login?op=login', form => {id => 'admin', password => 'b'});
  $t->content_like(qr/User name or password is wrong/);

  # Login success
  post_ok($t, '/_login?op=login', form => {id => 'admin', password => 'a'});
  $t->content_like(qr/Admin/);

  note 'Admin page - top';
  {
    $t->get_ok('/_admin');
    $t->content_like(qr/Admin/);
  }

  note 'Admin page -  User page';
  {
    $t->get_ok('/_admin/users');
    $t->content_like(qr/Admin Users/);
  }

  note 'Admin page - Create User';
  {
    # Page access
    $t->get_ok('/_admin/user/create');
    $t->content_like(qr/Create User/);

    # User name is empty
    post_ok($t, '/_admin/user/create?op=create', form => {id => ''});
    $t->content_like(qr/User id is empty/);

    # User name contain invalid character
    post_ok($t, '/_admin/user/create?op=create', form => {id => '&'});
    $t->content_like(qr/User id contain invalid character/);

    # User name is too long
    post_ok($t, '/_admin/user/create?op=create', form => {id => 'a' x 21});
    $t->content_like(qr/User id is too long/);

    # Password is empty
    post_ok($t, '/_admin/user/create?op=create', form => {id => 'a', password => ''});
    $t->content_like(qr/Password is empty/);

    # Password contain invalid character
    post_ok($t, '/_admin/user/create?op=create', form => {id => 'a', password => "\t"});
    $t->content_like(qr/Password contain invalid character/);

    # Both passwords mismatch
    post_ok($t, '/_admin/user/create?op=create', form => {id => 'a', password => 'a', password2 => 'b'});
    $t->content_like(qr/Both passwords/);

    # Create user
    post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto', name => 'Kimoto', email => 'kimoto@gitprep.example', password => 'a', password2 => 'a'});
    $t->content_like(qr/Success.*created/);
  }

  note 'Admin page - Users page';
  $t->get_ok('/_admin/users');
  $t->content_like(qr/Admin Users/);
  $t->content_like(qr/kimoto/);
  $t->content_like(qr/Kimoto/);
  $t->content_like(qr/kimoto\@gitprep\.example/);

  note 'Admin page - Reset password';
  {
    # Page access
    $t->get_ok('/reset-password?user=kimoto');
    $t->content_like(qr/Reset Password/);
    $t->content_like(qr/kimoto/);

    # Password is empty
    post_ok($t, '/reset-password?user=kimoto&op=reset', form => {password => ''});
    $t->content_like(qr/Password is empty/);

    # Password contains invalid character
    post_ok($t, '/reset-password?user=kimoto&op=reset', form => {password => "\t"});
    $t->content_like(qr/Password contains invalid character/);

    # Both passwords mismatch
    post_ok($t, '/reset-password?user=kimoto&op=reset', form => {password => 'a', password2 => 'b'});
    $t->content_like(qr/Both passwords/);

    # Reset password
    post_ok($t, '/reset-password?user=kimoto&op=reset', form => {password => 'a', password2 => 'a'});
    $t->content_like(qr/Success.*changed/);
  }

  note 'Admin page - Update user';
  {
    # Create user
    post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto-update', name => 'Kimoto-Update', email => 'kimoto-update@gitprep.example', password => 'a', password2 => 'a'});
    $t->content_like(qr/kimoto-update/);

    # Update user
    post_ok($t, '/_admin/user/update?op=update', form => {id => 'kimoto-update', name => 'Kimoto-Update2', email => 'kimoto-update2@gitprep.example'});
    $t->content_like(qr/Kimoto-Update2/);
    $t->content_like(qr/kimoto-update2\@gitprep\.example/);
  }

  note 'Admin page - Delete user';
  {
    # Create user
    post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto-tmp', email => 'kimoto-tmp@gitprep.example', password => 'a', password2 => 'a'});
    $t->content_like(qr/kimoto-tmp/);
    $t->get_ok('/_admin/users');
    $t->content_like(qr/kimoto-tmp/);

    # User does not exist
    post_ok($t, '/_admin/users?op=delete', form => {user => 'kimoto-notting'});
    $t->content_like(qr/Internal/);

    # User does not exist
    post_ok($t, '/_admin/users?op=delete', form => {user => 'kimoto-tmp'});
    $t->content_like(qr/User.*deleted/);
    $t->get_ok('/_admin/users');
    $t->content_unlike(qr/kimoto-tmp/);
  }

  note 'logout';
  $t->get_ok('/_logout');
  $t->content_like(qr/Users/);
  $t->get_ok('/_admin');
  $t->content_like(qr/Login/);
}

note 'Reset password';
{
  unlink $db_file;

  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  # Create admin user
  post_ok($t, '/_start?op=create', form => {password => 'a', password2 => 'a'});
  $t->content_like(qr/Login page/);;

  # Anonymous user can't access
  $t->get_ok('/reset-password');
  $t->content_like(qr/Users/);

  # Change password (reset_password conf on)
  $app->config->{admin}{reset_password} = 1;
  $t->get_ok('/reset-password');
  $t->content_like(qr/Reset Password/);
  post_ok($t, '/reset-password?op=reset', form => {password => 'b', password2 => 'b'});
  $t->content_like(qr/Success.*changed/);
  $app->config->{admin}{reset_password} = 0;

  # Login success
  post_ok($t, '/_login?op=login', form => {id => 'admin', password => 'b'});
  $t->content_like(qr/Admin/);

  # Create user
  post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto1', email => 'kimoto1@gitprep.example', password => 'a', password2 => 'a'});
  $t->content_like(qr/kimoto1/);
  post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto2', email => 'kimoto2@gitprep.example', password => 'a', password2 => 'a'});
  $t->content_like(qr/kimoto2/);

  # Logout
  $t->get_ok('/_logout');

  # Login as kimoto
  post_ok($t, '/_login?op=login', form => {id => 'kimoto1', password => 'a'});
  $t->get_ok('/')->content_like(qr/kimoto1/);

  # Don't change other user password
  $t->get_ok('/reset-password?user=kimoto2');
  $t->content_like(qr/Users/);
  post_ok($t, '/reset-password?user=kimoto2&op=reset', form => {password => 'b', password2 => 'b'});
  $t->content_like(qr/Users/);

  # Reset password
  $t->get_ok('/reset-password?user=kimoto1');
  $t->content_like(qr/Reset Password/);
  post_ok($t, '/reset-password?user=kimoto1&op=reset', form => {password => 'b', password2 => 'b'});

  # Login as kimoto
  $t->get_ok('/_logout');
  post_ok($t, '/_login?op=login', form => {id => 'kimoto1', password => 'b'});
  $t->get_ok('/')->content_like(qr/kimoto1/);
}

note 'Profile';
{
  unlink $db_file;
  rmtree $rep_home;

  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  # Create admin user
  post_ok($t, '/_start?op=create', form => {password => 'a', password2 => 'a'});
  $t->content_like(qr/Login page/);

  # Login as admin
  post_ok($t, '/_login?op=login', form => {id => 'admin', password => 'a'});

  # Create user
  post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto1', email => 'kimoto1@gitprep.example', password => 'a', password2 => 'a'});
  $t->content_like(qr/kimoto1/);
  post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto2', email => 'kimoto2@gitprep.example', password => 'a', password2 => 'a'});
  $t->content_like(qr/kimoto2/);

  # Login as kimoto1
  post_ok($t, '/_login?op=login', form => {id => 'kimoto1', password => 'a'});

  # Profile
  $t->get_ok('/kimoto1/_settings');
  $t->content_like(qr/Profile/);

  # Other user can't access
  $t->get_ok('/kimoto2/_settings');
  $t->content_like(qr/Users/);

  note 'Create repository';
  {
    # Create repository page
    $t->get_ok('/_new');
    $t->content_like(qr/Create repository/);

    # Not logined user can't access
    $t->get_ok('/_logout');
    $t->get_ok('/_new');
    $t->content_like(qr/Users/);
    post_ok($t, '/_login?op=login', form => {id => 'kimoto1', password => 'a'});

    # Create repository
    post_ok($t, '/_new?op=create', form => {project => 't1', description => 'Hello'});
    $t->content_like(qr/Create a new repository on the command line/);
    $t->content_like(qr/t1\.git/);
    $t->content_like(qr/Hello/);
    ok(-f "$rep_home/kimoto1/t1.git/git-daemon-export-ok");
    ok(-f "$rep_home/kimoto1/t1.git/hooks/post-update");

    # Create repository(first character is .)
    post_ok($t, '/_new?op=create', form => {project => '.dot', description => 'Dot'});
    $t->content_like(qr/Create a new repository on the command line/);
    $t->content_like(qr/\.dot\.git/);
    $t->content_like(qr/Dot/);

    # Create repository(with readme)
    post_ok($t, '/_new?op=create', form => {project => 't2', description => 'Hello', readme => 1});
    $t->content_like(qr/first commit/);
    $t->content_like(qr/t2\.git/);
    $t->content_like(qr/README\.md/);
    $t->content_like(qr/kimoto1\@gitprep\.example/);
    $t->content_like(qr/Hello/);

    # Settings page(doesn't has README)
    $t->get_ok('/kimoto1/t1/settings');
    $t->content_like(qr/Settings/);

    # Settings page(has README)
    $t->get_ok('/kimoto1/t2/settings');
    $t->content_like(qr/Settings/);

    # Create repository(with private)
    post_ok($t, '/_new?op=create', form => {project => 't_private', private => 1});
    $t->content_like(qr/t_private\.git/);
    $t->content_like(qr/icon-lock/);
  }

  note 'Project settings';
  {
    note 'Rename project';
    {
      # Empty
      post_ok($t, '/kimoto1/t2/settings?op=rename-project', form => {});
      $t->content_like(qr/Repository name is empty/);

      # Invalid character
      post_ok($t, '/kimoto1/t2/settings?op=rename-project', form => {'to-project' => '&'});
      $t->content_like(qr/Repository name contains invalid character\(s\) or is reserved/);

      # Rename project
      post_ok($t, '/kimoto1/t2/settings?op=rename-project', form => {'to-project' => 't3'});
      $t->content_like(qr/Repository name is renamed to t3/);
      post_ok($t, '/kimoto1/t3/settings?op=rename-project', form => {'to-project' => 't2'});
      $t->content_like(qr/Repository name is renamed to t2/);
    }

    note 'Change description';
    {
      # Change description(t1)
      post_ok($t, "/kimoto1/t1/settings?op=change-description", form => {description => 'あああ'});
      $t->content_like(qr/Description is changed/);
      $t->content_like(qr/あああ/);

      # Change description(t2)
      post_ok($t, "/kimoto1/t2/settings?op=change-description", form => {description => 'いいい'});
      $t->content_like(qr/Description is changed/);
      $t->content_like(qr/いいい/);
    }

    note 'Change default branch';
    {
      # Default branch default
      $t->get_ok('/kimoto1/t1/settings');
      $t->content_like(qr/master/);

      # Change default branch
      my $cmd = "git --git-dir=$rep_home/kimoto1/t2.git branch b1";
      system($cmd) == 0 or die "Can't execute git branch";
      $t->get_ok('/kimoto1/t2/settings');
      $t->content_like(qr/b1/);
      post_ok($t, "/kimoto1/t2/settings?op=save-settings", form => {'default-branch' => 'b1'});
      $t->content_like(qr/Settings is saved/);
      open my $fh, '-|', ($git_bin, "--git-dir=$rep_home/kimoto1/t2.git",
                          'symbolic-ref', '--short', 'HEAD') or
        die "Can't execute git symbolic-ref";
      my $changed = <$fh> // '';
      close $fh;
      chomp $changed;
      is($changed, 'b1');
    }

    note 'Delete project';
    {
      post_ok($t, '/kimoto1/t1/settings?op=delete-project');
      $t->content_like(qr/Repository t1 is deleted/);
      $t->get_ok('/kimoto1');
      $t->content_unlike(qr/t1/);
    }
  }
}

note 'fork';
{
  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  # Not logged in
  $t->get_ok("/kimoto1/t2/fork");
  $t->content_like(qr/Users/);

  # Login as kimoto2
  post_ok($t, '/_login?op=login', form => {id => 'kimoto2', password => 'a'});

  # Request fork of kimoto1/t2
  $t->get_ok("/kimoto1/t2/fork");
  $t->content_like(qr(Create a new fork));
  $t->content_like(qr/いいい/);

  # Fork kimoto1/t2
  post_ok($t, '/kimoto1/t2/fork', form => {op => 'fork',
                                           forked_project_id => 't2',
                                           description => qr/いいい/,
                                           single => 'yes'});
  $t->content_like(qr#Repository forked from kimoto1/t2#);
  $t->content_like(qr/いいい/);

  # Request forking kimoto1/t2 again
  $t->get_ok("/kimoto1/t2/fork");
  $t->content_like(qr(Instead of forking again, you might consider reusing));

  # Try forking kimoto1/t2 anyway with the same name.
  post_ok($t, '/kimoto1/t2/fork', form => {op => 'fork',
                                           forked_project_id => 't2',
                                           description => qr/いいい/,
                                           single => 'yes'});
  $t->content_like(qr#The repository t2 already exists on this account#);
}

note 'Network';
{
  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  $t->get_ok("/kimoto1/t2/network");
  $t->content_like(qr/Members of the t2/);
  $t->content_like(qr/My branch.*kimoto1.*t2.*master/s);
  $t->content_like(qr/Member branch.*kimoto2.*t2.*b1/s);

  note 'Graph';
  {
    $t->get_ok("/kimoto1/t2/network/graph/master...kimoto2/t2/b1");
    $t->content_like(qr/Graph/);
    $t->content_like(qr/first commit/);
  }
}

note 'Delete branch';
{
  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  # No delete branch button
  $t->get_ok("/kimoto1/t2/branches");
  $t->content_like(qr/Branches/);
  $t->content_unlike(qr/Delete branch/);

  # Can't delete branch when no login
  post_ok($t, '/kimoto1/t2/branches?op=delete', form => {branch => 'tmp_branch'})
    ->content_like(qr/Users/);


  # Login as kimoto1
  post_ok($t, '/_login?op=login', form => {id => 'kimoto1', password => 'a'});
  my $cmd = "git --git-dir=$rep_home/kimoto1/t2.git branch tmp_branch";
  system($cmd) == 0 or die "Can't execute git branch";
  $t->get_ok("/kimoto1/t2/branches");
  $t->content_like(qr/Delete/);
  $t->content_like(qr/tmp_branch/);

  # Delete branch
  post_ok($t, '/kimoto1/t2/branches?op=delete', form => {branch => 'tmp_branch'});
  $t->content_like(qr/Branch tmp_branch has been deleted/);
  $t->get_ok('/kimoto1/t2/branches');
  $t->content_unlike(qr/tmp_branch/);
}

note 'Private repository and collaborator';
{
  unlink $db_file;
  rmtree $rep_home;

  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  # Create admin user
  post_ok($t, '/_start?op=create', form => {password => 'a', password2 => 'a'});
  $t->content_like(qr/Login page/);

  # Login success
  post_ok($t, '/_login?op=login', form => {id => 'admin', password => 'a'});
  $t->content_like(qr/Admin/);

  # Create user
  post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto', email => 'kimoto@gitprep.example', password => 'a', password2 => 'a'});
  $t->content_like(qr/Success.*created/);
  post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto2', email => 'kimoto2@gitprep.example', password => 'a', password2 => 'a'});
  $t->content_like(qr/Success.*created/);

  # Login as kimoto
  post_ok($t, '/_login?op=login', form => {id => 'kimoto', password => 'a'});
  $t->get_ok('/')->content_like(qr/kimoto/);

  # Create repository
  post_ok($t, '/_new?op=create', form => {project => 't1', description => 'Hello', readme => 1});
  $t->content_like(qr/README/);

  # Check private repository
  post_ok($t, "/kimoto/t1/settings?op=save-settings", form => {private => 1});
  $t->content_like(qr/Settings is saved/);
  my $is_private = $t->app->dbi->model('project')->select(
    'private',
    where => {user => $app->gitprep_api->get_user_row_id('kimoto'), id => 't1'}
  )->value;
  is($is_private, 1);

  # Can access repository myself
  $t->get_ok("/kimoto/t1");
  $t->content_like(qr/README/);

  # Login as kimoto2
  post_ok($t, '/_login?op=login', form => {id => 'kimoto2', password => 'a'});
  $t->get_ok('/')->content_like(qr/kimoto2/);

  # Can't access private repository
  $t->get_ok("/kimoto/t1");
  $t->content_like(qr/t1 is a private repository/);

  # Login as kimoto
  post_ok($t, '/_login?op=login', form => {id => 'kimoto', password => 'a'});
  $t->get_ok('/')->content_like(qr/kimoto/);

  # Add collaborator
  post_ok($t, "/kimoto/t1/settings/collaboration?op=add", form => {collaborator => 'kimoto2'});
  $t->content_like(qr/Collaborator kimoto2 is added/);

  # Login as kimoto2
  post_ok($t, '/_login?op=login', form => {id => 'kimoto2', password => 'a'});
  $t->get_ok('/')->content_like(qr/kimoto2/);

  # Can access private repository from collaborator
  $t->get_ok("/kimoto/t1");
  $t->content_like(qr/README/);

  # Login as kimoto
  post_ok($t, '/_login?op=login', form => {id => 'kimoto', password => 'a'});
  $t->get_ok('/')->content_like(qr/kimoto/);

  # Delete collaborator
  post_ok($t, "/kimoto/t1/settings/collaboration?op=remove", form => {collaborator => 'kimoto2'});
  $t->content_like(qr/Collaborator kimoto2 is removed/);

  # Login as kimoto2
  post_ok($t, '/_login?op=login', form => {id => 'kimoto2', password => 'a'});
  $t->get_ok('/')->content_like(qr/kimoto2/);

  # Can't access private repository
  $t->get_ok("/kimoto/t1");
  $t->content_like(qr/t1 is a private repository/);
}

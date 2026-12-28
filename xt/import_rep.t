use Test::More 'no_plan';
use strict;
use warnings;

use FindBin;
use utf8;
use lib "$FindBin::Bin/../lib";
#use lib "$FindBin::Bin/../extlib/lib/perl5";
use File::Path 'rmtree';
use Encode qw/encode decode/;

use Test::Mojo;

# Data directory
my $data_dir = "$FindBin::Bin/import_rep";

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
use Gitprep::Repository;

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

note 'import_rep';
{
  unlink $db_file;
  rmtree $rep_home;

  system("$FindBin::Bin/../setup_database", $db_file) == 0
    or die "Can't setup $db_file";
  my $app = Mojo::Server->new->load_app("$FindBin::Bin/../script/gitprep");
  my $git = $app->git;

  my $t = Test::Mojo->new($app);
  $t->ua->max_redirects(3);

  # Create admin user
  post_ok($t, '/_start?op=create', form => {password => 'a', password2 => 'a'});
  $t->content_like(qr/Login page/);

  # Login as admin
  post_ok($t, '/_login?op=login', form => {id => 'admin', password => 'a'});
  $t->content_like(qr/Admin/);

  # Create user
  post_ok($t, '/_admin/user/create?op=create', form => {id => 'kimoto', email => 'kimoto@foo.com', password => 'a', password2 => 'a'});
  $t->content_like(qr/Success.*created/);

  # Import repositories
  my $rep_dir = "$FindBin::Bin/basic/rep/kimoto";
  chdir "$FindBin::Bin/../script"
    or die "Can't change directory: $!";
  my @cmd = ('./import_rep', '-c', $config_file, '-u', 'kimoto', $rep_dir);
  system(@cmd) == 0
    or die "Command fail: @cmd";

  my $rep_info = Gitprep::Repository->new('kimoto', 'gitprep_t');

  # Branches
  my %branches = map { $_ => 1 } @{$git->branch_names($rep_info)};
  ok($branches{b1});
  ok($branches{b2});
  ok($branches{master});

  # Tags
  my %tags = map { $_->{name} => 1 } @{$git->tags($rep_info)};
  ok($tags{t1});
  ok($tags{test_tag1});

  # Description
  ok(-f "$rep_home/kimoto/gitprep_t.git/description");

  # Default branch
  ok($git->current_branch($rep_info) eq 'master');
}

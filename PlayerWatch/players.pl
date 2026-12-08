# Loads PlayerWatch.dylib and runs one of its functions: players.pl <dylib> watch
use strict;
use warnings;
use DynaLoader;

my ($library, $function) = @ARGV;
die "usage: players.pl <dylib> watch\n" unless $library && ($function // "") eq "watch";
my $handle = DynaLoader::dl_load_file($library, 0) or die DynaLoader::dl_error();
my $symbol = DynaLoader::dl_find_symbol($handle, $function) or die "missing $function\n";
DynaLoader::dl_install_xsub("main::run", $symbol);
&main::run;

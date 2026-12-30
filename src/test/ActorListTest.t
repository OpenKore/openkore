#!/usr/bin/env perl
use strict;
use FindBin qw($RealBin);
use lib "$RealBin", "$RealBin/..", "$RealBin/../deps", "$RealBin/../auto/XSTools", "$RealBin/../..";
use Test::More;
use ActorListTest;

ActorListTest->start();
Test::More::done_testing();

#!/usr/bin/perl
# Put variables into one Steam game's launch options and take them out again, losslessly.
#
#   steam-launch-options.pl status|any|preflight|install|restore APPID JOURNAL [--wrapper PATH | --keep PATH...] [--create] [KEY=VALUE...]
#   steam-launch-options.pl vars APPID...
#   steam-launch-options.pl options APPID...
#
# status     exit 0 and "installed" when every KEY=VALUE is in the game's launch options in
#            every Steam account that has the game; else "absent", exit 1. Reads only, and
#            reads the variables in front of a program too: options that start with one are
#            refused only for writing.
# any        exit 0 and "some" when every KEY=VALUE is in the game's launch options in at least
#            one Steam account that has the game; else "none", exit 1. Reads only, as status.
#            Phantom Blade Zero's installer asks it whether a switch someone put in themselves
#            is left in any account (2026-12-15).
# vars       "APPID KEY=VALUE" for each word before each game's program, one a line, of the first
#            Steam account that has the game: what NotProton's rows switched on for it are. Reads
#            only; many games in one run.
# options    "APPID OPTIONS" for each game, its whole launch options as the first Steam account
#            that has the game holds them, with VDF's escapes undone and line breaks as spaces;
#            "APPID " when they are empty, nothing when no account has the game. Reads only: for
#            a game's report (issue 420, 2026-12-19).
# preflight  what install would refuse, without writing.
# install    each missing KEY=VALUE goes in front of the options; a KEY with another value
#            gets ours. JOURNAL records what each account had, so restore can give it back.
# restore    a KEY that still has our value is taken out, or gets back the value it had;
#            one the user changed since is theirs and stays. JOURNAL is removed.
#
# --create, for install and preflight: an account whose settings have Steam's list of games
# but no entry for this one gets an entry holding only its LaunchOptions, written like the
# entries beside it. The journal records it as created with empty options, so restore leaves
# the field empty, as for options that were empty. That is how a game fix's switch goes in
# before the game is installed (RowsByGame, the user's 2026-12-14 decision): once the switch is
# there, the game's fix files go in with Steam open. Without --create a game Steam has no entry
# for is refused, as before. Status and restore ignore it.
#
# --wrapper PATH is a program of ours that Steam is to run with the game's command: it goes
# in as "PATH" right before %command%, counts for status, and restore takes it out where
# install put it. PATH is absolute and has no quote, backslash, dollar or backquote.
#
# --keep PATH, which may be given more than once, is a program of ours that a game's fix put
# right before %command% (F1 25's and EA SPORTS FC 27's play scripts; RowsByGame names the one of
# the game): the variables go in front of it, and it stays where it is. It is never put in, never
# taken out and not needed for status. It counts only written as the fix writes it, "PATH" in
# double quotes; any other program is refused as before. Not with --wrapper.
#
# Options with no %command% that start with - or + are arguments alone, such as --launcher-skip.
# Steam puts those after the game's command, so they are read as "%command% " and then the same
# text, and written that way (issue 436, 2026-12-23). Restore takes that %command% out again
# when nothing else is left in front of it.
#
# Only leading VAR=value words before %command% are looked at: options with any other
# program are refused, and everything else in them is kept byte for byte, as is the rest of
# the file.
# Steam rewrites localconfig.vdf when it quits, so nothing is written while it runs.
# The same VDF reader as fh6-launch-options.pl, for any app id.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
use strict; use warnings; use JSON::PP; use File::Copy qw(copy); use Text::ParseWords qw(shellwords);
my ($mode,$app,$journal,@rest)=@ARGV;
my $usage="usage: steam-launch-options.pl status|any|preflight|install|restore APPID JOURNAL [--wrapper PATH | --keep PATH...] [--create] [KEY=VALUE...]\n       steam-launch-options.pl vars|options APPID...\n";
my @apps;if(defined $mode && ($mode eq 'vars' || $mode eq 'options')){@apps=grep { defined } ($app,$journal,@rest);die $usage unless @apps && !grep { !/^\d+$/ } @apps;@rest=();undef $journal;}
my $wrapper;my @keep;my @pairs;my $create=0;
while(@rest){my $a=shift @rest;if($a eq '--wrapper'){$wrapper=shift @rest;die $usage unless defined $wrapper;}elsif($a eq '--keep'){my $k=shift @rest;die $usage unless defined $k;push @keep,$k;}elsif($a eq '--create'){$create=1;}else{push @pairs,$a;}}
die $usage if defined $wrapper && @keep;
$create=0 unless $mode eq 'install' || $mode eq 'preflight';
die $usage unless $mode eq 'vars' || $mode eq 'options' || defined $journal && $mode =~ /^(status|any|preflight|install|restore)$/ && $app =~ /^\d+$/ && (@pairs || defined $wrapper);
die "not a wrapper path this can write: $wrapper\n" if defined $wrapper && $wrapper !~ m{^/[^"\\\$`\n]+$};
for my $k(@keep){die "not a path this can keep: $k\n" unless $k =~ m{^/[^"\\\$`\n]+$};}
my %want;
for my $p(@pairs){die "not KEY=VALUE: $p\n" unless $p =~ /^([A-Za-z_][A-Za-z0-9_]*)=([^\s"'\\]*)$/;$want{$1}=$2;}
my $steam="$ENV{HOME}/Library/Application Support/Steam";
my $list="userlocalconfigstore/software/valve/steam/apps";
my $where="$list/$app";
sub readfile { my($f)=@_;open my $h,'<',$f or die "$f: $!\n";local $/;return <$h>; }
sub decode_vdf { my($s)=@_;$s =~ s/\\([\\"])/$1/g;return $s; }
sub encode_vdf { my($s)=@_;$s =~ s/([\\"])/\\$1/g;return '"'.$s.'"'; }
# The next token at pos($_[0]): a quoted string, { or }, after blanks and // comments, as
# [token, start, end]; undef at the end or before anything else. A quoted string is read by its
# closing quote, one not escaped by an odd run of backslashes, and not by one regular expression
# over the whole string: Perl stops such an expression after 65534 repeats, and a string in
# localconfig.vdf can be longer than that (issue 419, 2026-12-19).
sub vdf_token {
 my $t=\$_[0];
 1 while $$t =~ /\G(?:\s+|\/\/[^\n]*(?:\n|$))/gc;
 my $start=pos($$t)//0;my $c=substr($$t,$start,1);
 if($c eq '{' || $c eq '}'){pos($$t)=$start+1;return [$c,$start,$start+1];}
 return undef unless $c eq '"';
 my $i=$start+1;
 while(1){
  my $q=index($$t,'"',$i);return undef if $q<0;
  my $b=$q;--$b while $b>$start+1 && substr($$t,$b-1,1) eq '\\';
  if(($q-$b)%2){$i=$q+1;next;}
  pos($$t)=$q+1;return [substr($$t,$start,$q+1-$start),$start,$q+1];
 }
}
# [start, end, value] of the app's LaunchOptions, or an empty span where the field can go in.
# With no entry for the app: undef, and $listclose and $sibling say where the list of games
# ends and where its first entry starts (for --create).
my($listclose,$sibling);
sub locate {
 my($text)=@_;my @stack;my $pending;my @matches;my $insert;undef $listclose;undef $sibling;
 pos($text)=0;
 while(my $tok=vdf_token($text)){
  my($token,$start,$end)=@$tok;
  if($token eq '{'){die "Malformed Steam config\n" unless defined $pending;push @stack,lc $pending;undef $pending;next;}
  if($token eq '}'){die "Malformed Steam config\n" if defined $pending || !@stack;my $at=join('/',@stack);$insert=$start if $at eq $where;$listclose=$start if $at eq $list && !defined $listclose;pop @stack;next;}
  my $value=decode_vdf(substr($token,1,-1));
  if(!defined $pending){$sibling=$start if !defined $sibling && join('/',@stack) eq $list;$pending=$value;next;}
  push @matches,[$start,$end,$value] if join('/',@stack) eq $where && lc($pending) eq 'launchoptions';
  undef $pending;
 }
 die "Ambiguous or malformed Steam config\n" if @stack || defined $pending || @matches>1 || substr($text,pos($text)//0) =~ /\S/;
 return $matches[0] if @matches;return defined($insert)?[$insert,$insert,'']:undef;
}
# The options as Steam reads them: %command% for empty ones, and in front of arguments alone.
# Only a first word that starts with - or + is taken for an argument: a line that starts with
# anything else and has no %command% is left to words(), which refuses it.
sub arguments { my($s)=@_;return $s =~ /^\s*[-+]/ && index($s,'%command%')<0; }
sub whole { my($s)=@_;return '%command%' unless $s =~ /\S/;return arguments($s)?"%command% $s":$s; }
# What stands before %command%: vars, the leading VAR=value words as [start, end, key, value];
# wrapper, [start, end] of our wrapper (or of a --keep program) when it is the word right
# before %command%; command, where %command% starts. Dies on any other program or no %command%.
sub words {
 my($s)=@_;my @out;my $wr;pos($s)=0;my $program="The launch options start with a program, not variables; set them by hand.\n";
 while($s =~ /\G\s*((?:[^\s"'\\]|"(?:\\.|[^"\\])*"|'[^']*'|\\.)+)/gc){
  my($a,$b,$t)=($-[1],$+[1],$1);my @w=shellwords($t);die "Unsupported launch option quoting\n" unless @w==1;
  return {vars=>\@out,wrapper=>$wr,command=>$a} if $w[0] eq '%command%';
  # status only reads: past the variables, a program that is not ours ends what there is to read.
  return {vars=>\@out,wrapper=>$wr,command=>$a} if ($mode eq 'status' || $mode eq 'vars') && (defined $wr || !(defined $wrapper && $w[0] eq $wrapper)) && $w[0] !~ /^[A-Za-z_][A-Za-z0-9_]*=/s;
  die $program if defined $wr;
  if(defined $wrapper && $w[0] eq $wrapper){$wr=[$a,$b];next;}
  # A kept program only as its fix writes it: the exact text "PATH", nothing else.
  if(grep { $t eq '"'.$_.'"' } @keep){$wr=[$a,$b];next;}
  die $program unless $w[0] =~ /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/s;
  push @out,[$a,$b,$1,$2];
 }
 die "The launch options have no %command%\n";
}
# The options with %$set given (KEY=>VALUE) and %$drop taken out (KEY=>VALUE they must still have);
# $wrap 'add' puts our wrapper before %command%, 'remove' takes it out.
sub edit {
 my($old,$set,$drop,$wrap)=@_;my $s=whole($old);
 my $p=words($s);my @w=@{$p->{vars}};my %seen;my @edits;
 if(defined $wrap && $wrap eq 'add' && !$p->{wrapper}){push @edits,[$p->{command},$p->{command},'"'.$wrapper.'" '];}
 if(defined $wrap && $wrap eq 'remove' && $p->{wrapper}){my($a,$b)=@{$p->{wrapper}};pos($s)=$b;my $e=$b;$e=$+[0] if $s =~ /\G\s+/gc;push @edits,[$a,$e,''];}
 for my $t(@w){my($a,$b,$k,$v)=@$t;
  if(exists $set->{$k}){push @edits,[$a,$b,"$k=$set->{$k}"] if $v ne $set->{$k};$seen{$k}=1;}
  elsif(exists $drop->{$k} && $v eq $drop->{$k}){pos($s)=$b;my $e=$b;$e=$+[0] if $s =~ /\G\s+/gc;push @edits,[$a,$e,''];}
 }
 for my $e(sort { $b->[0] <=> $a->[0] } @edits){substr($s,$e->[0],$e->[1]-$e->[0],$e->[2]);}
 my @add=map { "$_=$set->{$_}" } grep { !$seen{$_} } sort keys %$set;
 return (@add?join(' ',@add).' ':'').$s;
}
# The text of a new entry for the app holding only its LaunchOptions, and where it goes: before
# the line that closes the list of games, indented as the first entry of the list is (Steam's
# own layout: the name, then its braces on lines of their own). A list written on one line gets
# the entry on that line. undef where the file has no list of games.
sub entry {
 my($text,$options)=@_;return undef unless defined $listclose;
 my $line=rindex($text,"\n",$listclose-1)+1;my $close=substr($text,$line,$listclose-$line);
 return [$listclose,'"'.$app.'" { "LaunchOptions" '.encode_vdf($options).' } '] unless $close =~ /^[ \t]*$/;
 my $in=$close."\t";
 if(defined $sibling){my $l=rindex($text,"\n",$sibling-1)+1;my $s=substr($text,$l,$sibling-$l);$in=$s if $s =~ /^[ \t]*$/;}
 return [$line,"$in\"$app\"\n$in\{\n$in\t\"LaunchOptions\"\t\t".encode_vdf($options)."\n$in\}\n"];
}
sub current { my($old)=@_;my %h;my $s=whole($old);my $p=words($s);$h{$_->[2]}//=$_->[3] for @{$p->{vars}};return (\%h,$p->{wrapper}?1:0); }
my @files;
if(opendir(my $users,"$steam/userdata")){
 @files=sort map { "$steam/userdata/$_/config/localconfig.vdf" } grep { /^\d+$/ && -f "$steam/userdata/$_/config/localconfig.vdf" } readdir($users);
 closedir $users;
}
if($mode eq 'vars' || $mode eq 'options'){
 my %text;$text{$_}=readfile($_) for @files;
 for my $a(@apps){$where="userlocalconfigstore/software/valve/steam/apps/$a";
  for my $f(@files){my $loc=eval { locate($text{$f}) };next unless $loc;
   if($mode eq 'options'){(my $o=$loc->[2])=~s/\\(.)/$1/gs;$o=~s/[\r\n]+/ /g;print "$a $o\n";last;}
   my $s=whole($loc->[2]);
   my $p=eval { words($s) };last unless $p;print "$a $_->[2]=$_->[3]\n" for @{$p->{vars}};last;}
 }
 exit 0;
}
my $saved=-f $journal?decode_json(readfile($journal)):{};
my @changes;my $found=0;my $missing=0;my $whole=0;
for my $f(@files){
 my $text=readfile($f);my $loc=locate($text);
 if(!$loc && $create){
  # No entry for the game in this account: one made, holding only the options with ours.
  my $new=edit('',\%want,{},defined $wrapper?'add':undef);my $e=entry($text,$new);next unless $e;++$found;
  if($mode eq 'install' && !exists $saved->{$f}){
   $saved->{$f}={created=>JSON::PP::true,empty=>JSON::PP::true,vars=>{map { ($_=>{ours=>$want{$_},was=>undef}) } keys %want}};
   $saved->{$f}{wrapper}={ours=>$wrapper} if defined $wrapper;
  }
  my $next=$text;substr($next,$e->[0],0,$e->[1]);push @changes,[$f,$text,$next];next;
 }
 next unless $loc;++$found;my $old=$loc->[2];my $new;
 my($have,$wrapped)=current($old);
 if($mode eq 'status' || $mode eq 'any'){ my $m=0;for my $k(keys %want){ $m++ unless defined $have->{$k} && $have->{$k} eq $want{$k}; } $m++ if defined $wrapper && !$wrapped;$missing+=$m;$whole++ unless $m; next; }
 if($mode eq 'restore'){
  next unless exists $saved->{$f};my %set;my %drop;
  for my $k(keys %{$saved->{$f}{vars}||{}}){
   my $ours=$saved->{$f}{vars}{$k}{ours};my $was=$saved->{$f}{vars}{$k}{was};
   next unless defined $have->{$k} && $have->{$k} eq $ours;
   if(defined $was){$set{$k}=$was;}else{$drop{$k}=$ours;}
  }
  # Keys restored to an earlier value keep their place; the others go.
  $new=edit($old,\%set,\%drop,(defined $wrapper && exists $saved->{$f}{wrapper})?'remove':undef);
  $new='' if $saved->{$f}{empty} && $new eq '%command%';
  # The user's line is arguments alone now: nothing of ours is in it.
  $new=$old if arguments($old);
  # Arguments alone, as they were: the %command% install put in front of them goes too.
  $new=$1 if $saved->{$f}{arguments} && $new =~ /^%command% (.*)$/s && arguments($1);
 } else {
  $new=edit($old,\%want,{},defined $wrapper?'add':undef);
  if($mode eq 'install'){
   $saved->{$f}{empty}=JSON::PP::true if !exists $saved->{$f} && $old !~ /\S/;
   $saved->{$f}{arguments}=JSON::PP::true if !exists $saved->{$f} && arguments($old);
   $saved->{$f}{wrapper}={ours=>$wrapper} if defined $wrapper && !$wrapped && !(exists $saved->{$f} && exists $saved->{$f}{wrapper});
   for my $k(keys %want){
    next if (exists $saved->{$f} && exists $saved->{$f}{vars} && exists $saved->{$f}{vars}{$k}) || (defined $have->{$k} && $have->{$k} eq $want{$k});
    $saved->{$f}{vars}{$k}={ours=>$want{$k},was=>$have->{$k}};
   }
  }
 }
 next if $new eq $old;
 my $replacement=encode_vdf($new);$replacement='"LaunchOptions" '.$replacement."\n\t\t\t\t\t" if $loc->[0]==$loc->[1];
 my $next=$text;substr($next,$loc->[0],$loc->[1]-$loc->[0],$replacement);
 push @changes,[$f,$text,$next];
}
if($mode eq 'status'){ my $ok=$found && !$missing;print $ok?"installed\n":"absent\n";exit($ok?0:1); }
if($mode eq 'any'){ print $whole?"some\n":"none\n";exit($whole?0:1); }
die "The game is missing from Steam's user settings. Start it once in Steam first.\n" unless $found || $mode eq 'restore';
# MGVF_STEAM_RUNNING=0 or 1 answers for a test, which must not see the Steam of the Mac it runs on.
if(@changes){my $forced=$ENV{MGVF_STEAM_RUNNING}//'';my $ps=$forced eq '0'?'':$forced eq '1'?"/steam_osx\n":`/bin/ps -axo comm=`;die "Quit Steam first: it rewrites the launch options when it quits. Nothing was changed.\n" if $ps =~ m{(?:/Steam\.app/Contents/MacOS/steam|/steam_osx)\s*$}m;}
exit 0 if $mode eq 'preflight';
for my $c(@changes){die "Steam's settings changed meanwhile; try again with Steam closed.\n" unless readfile($c->[0]) eq $c->[1];}
for my $c(@changes){my($f,$before,$after)=@$c;
 my $backup="$f.mgf-backup";copy($f,$backup) or die "$backup: $!\n" unless -e $backup;
 open my $o,'>',"$f.mgf-new" or die "$f.mgf-new: $!\n";print $o $after;close $o or die "$f.mgf-new: $!\n";
 chmod((stat($f))[2]&07777,"$f.mgf-new");rename "$f.mgf-new",$f or die "$f: $!\n";
}
if($mode eq 'restore'){unlink $journal if -f $journal;}
elsif(%$saved){open my $o,'>',"$journal.tmp" or die "$journal.tmp: $!\n";print $o JSON::PP->new->canonical->pretty->encode($saved);close $o;rename "$journal.tmp",$journal or die "$journal: $!\n";}
print "launch options ready\n";

# Lines after the first 100 are loaded in larger pieces.
1i
a\b
é

.
1,$t$
1,$t$
1,$t$
1,$t$
1,$t$
1,$t$
g/./s/$/ x/
311s/^/unique /
$s/^/last /
w build/big-file.txt
E build/big-file.txt
$=
300,304n
g/unique/n
g/^last.*x$/n
?unique?n
/^é/n
v/ x$/s/^$/empty/
300ka
290,299d
'an
298,302j
'an
u
300,304n
g/^[^a]* x$/d
$=
u
,s/^a.*/A/
200,210n
200,$d
$n
Q

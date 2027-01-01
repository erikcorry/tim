# Each command changes some of the lines that have not been visited yet.  The
# others are still visited.
1,3g/./.+1,$s/golden/GOLDEN/\
s/$/!/
,n
1,3g/a/.+1,$s/crowd/CROWD/\
.t$\
s/^/+/
,n
1,3g/h/.,$s/[cC]/k/g\
.n\
s/$/?/
,n
1,3v/zzz/.+1,$s/h/H/\
s/a/A/
,n
Q

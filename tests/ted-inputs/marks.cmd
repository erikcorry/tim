6,$d
# Setting a mark is not a change.
2ka
'an
# The mark stays with the text when lines are changed, joined and split.
'as/^/>> /
'as/That/This/
'an
1,3j
'an
s/This/\
&/
'an
s/\(This\) \(floats\)/\2\
\1/
'an
# It survives cutting and putting.
'ad
'an
1x
'an
$x
'an
# Two marks on the same line.
1ka
1kb
1m$
'an
'bn
1D
,D
# Changing lines.
2kc
3kd
2,3c
new two
new three
.
'cn
'dn
2,3c
just one
.
'cn
'dn
# Undo goes back to the marks that the document had.
u
'dn
U
'dn
# A 'g' command.
g/a/ka
'an
g/./s/^/-\
/
'an
g/just/d
$x
'cn
'dn
# Errors.
k
k1
kA
2k a
2kax
0ka
'
'1p
'zp
's/a/b/p
Q

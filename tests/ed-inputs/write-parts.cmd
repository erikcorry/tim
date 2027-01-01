# The number of bytes shows whether the lines and newlines are right.
w build/write-parts.txt
2,3w build/write-parts-2.txt
r build/write-parts-2.txt
,n
1W build/write-parts-2.txt
$w build/write-parts-3.txt
2,$-1W build/write-parts-3.txt
2s/o/0/g
3d
w build/write-parts.txt
E build/write-parts.txt
,n
r build/write-parts-3.txt
,n
Q

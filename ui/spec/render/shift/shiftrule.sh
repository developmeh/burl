#!/usr/bin/env bash
# shiftrule.sh SCENARIOS_TSV NAMES MANIFEST_DIR > new.tsv
# THE RULE (DESK-TREENAV path row, H=22). In each scenario listed in NAMES
# (the ones whose frame failed the shift proof untouched), a pointer action
# whose press point x lies inside the frame's `body` pane gets its y values
# += 22, unless the press point lies inside the frame's `body.recipe_run`
# rectangle (a bottom-anchored bar/panel the row does not move). Press point
# = (x,y) of the first pair. Actions and y fields:
#   click, right-click, pointer, decorate-pointer, drag, drag-hover, add-cursor:  x:y
#   select, read-select, matrix-drag, matrix-drag-hover:                         x1:y1:x2:y2  (y1 and y2)
#   matrix-wheel, calendar-wheel, guidance-wheel:                                x:y:notches   (y)
# EXCEPTION, stated, by name (the clicks happen in the Updates view, which
# has no path row): updates-back-card-control updates-back-link
# updates-back-no-card updates-filter-row updates-remarks-row-click updates-row-click
set -eu
tsv=$1; names=$2; man=$3
meta=$(mktemp); trap 'rm -f "$meta"' EXIT
for n in $(cat "$names"); do
  jq -r --arg n "$n" '(([.regions[]|select(.name=="body")|.bbox]|first) as $b | ([.regions[]|select(.name=="body.recipe_run" or .name=="panel")|.bbox]|first // [-1,-1,0,0]) as $r | "\($n)\t\($b[0])\t\($b[2])\t\($r[0])\t\($r[1])\t\($r[2])\t\($r[3])")' "$man/$n.json"
done >"$meta"
awk -F'\t' -v OFS='\t' -v H=22 '
BEGIN{ex["updates-back-card-control"]=ex["updates-back-link"]=ex["updates-back-no-card"]=ex["updates-filter-row"]=ex["updates-remarks-row-click"]=ex["updates-row-click"]=1}
NR==FNR{bx[$1]=$2;bw[$1]=$3;rx[$1]=$4;ry[$1]=$5;rw[$1]=$6;rh[$1]=$7;next}
/^#/||!($1 in bx)||($1 in ex){print;next}
{n=split($2,a,",");for(i=1;i<=n;i++){m=split(a[i],b,":");t=b[1];px=b[2]+0;py=b[3]+0
  if(px<bx[$1]||px>=bx[$1]+bw[$1])continue
  if(rw[$1]>0&&px>=rx[$1]&&px<rx[$1]+rw[$1]&&py>=ry[$1]&&py<ry[$1]+rh[$1])continue
  if(t~/^(click|right-click|pointer|decorate-pointer|drag|drag-hover|add-cursor)$/&&m==3){b[3]=b[3]+H}
  else if(t~/^(select|read-select|matrix-drag|matrix-drag-hover)$/&&m==5){b[3]=b[3]+H;b[5]=b[5]+H}
  else if(t~/^(matrix-wheel|calendar-wheel|guidance-wheel)$/&&m==4){b[3]=b[3]+H}
  else continue
  s=b[1];for(j=2;j<=m;j++)s=s":"b[j];a[i]=s}
  s=a[1];for(i=2;i<=n;i++)s=s","a[i];$2=s}1' "$meta" "$tsv"

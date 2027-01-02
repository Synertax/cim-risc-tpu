# check.sh <cell> <k|m|x>: KLayout rules, Magic rules, extraction
c=$1; w=/tmp/chk_$1_$2; rm -rf $w; mkdir -p $w; cd $w; RC=/foss/pdks/sky130A/libs.tech/magic/sky130A.magicrc; O=/fp/cap/out
[ -s $O/$c.gds ] || { echo "exit 9 $c $2 NO FILE" >> $O/check.done; exit 9; }
case $2 in
k) klayout -b -r /foss/pdks/sky130A/libs.tech/klayout/drc/sky130A_mr.drc -rd input=$O/$c.gds -rd topcell=${3:-$c} -rd report=$w/r.xml -rd feol=true -rd beol=true -rd offgrid=true -rd seal=false -rd thr=3 > k.log 2>&1
   python3 - $w/r.xml > $O/$c.kdrc.txt <<'P'
import sys,re,collections
t=open(sys.argv[1]).read(); n=collections.Counter(re.findall(r"<category>'?([^<']+)'?</category>",t)); print('KLayout: violations',sum(n.values()),dict(n)); 
for k in n: 
    m=re.search(r"<category>'?%s'?</category>.*?<value>(.*?)</value>"%re.escape(k),t,re.S); print(k,m and m[1][:150])
P
   ;;
m) printf 'gds read %s\nload %s\nselect top cell\ndrc style drc(full)\ndrc euclidean on\nset r [drc listall why]\nset n 0\nforeach {a b} $r { puts "DRC [llength $b] $a [lindex $b 0]"; incr n [llength $b] }\nputs "MAGIC violations $n"\nquit -noprompt\n' $O/$c.gds ${3:-$c} > m.tcl; magic -dnull -noconsole -rcfile $RC m.tcl 2>&1 | grep -E "^DRC|MAGIC|rror" > $O/$c.mdrc.txt;;
x) printf 'gds read %s\nload %s\nselect top cell\nextract no all\nextract do local\nextract all\next2spice lvs\next2spice -o %s\nquit -noprompt\n' $O/$c.gds ${3:-$c} $O/$c.spice > x.tcl; magic -dnull -noconsole -rcfile $RC x.tcl > x.log 2>&1; tail -3 x.log;;
esac; echo "exit $? $c $2" >> $O/check.done

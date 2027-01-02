# final.sh <database>: all corners and the block's rules side by side, two at a time (memory)
cd /fp/out; d=$1; rm -f fin_*.log
printf '%s\n' "ss_n40C_1v60 max timing" "ff_n40C_1v95 min timing" "ss_100C_1v60 max timing" "tt_025C_1v80 max timing" "ss_n40C_1v60 max rules" "ff_n40C_1v95 min rules" |
 xargs -P 2 -L 1 bash -c 'L=fin_$1_$2_$3.log; CRN=$1 RC=$2 PART=$3 THR=5 IN=$0 openroad -exit /fp/scripts/final.tcl > $L 2>&1; echo "exit $?" >> $L' $d
echo done > fin_all.log

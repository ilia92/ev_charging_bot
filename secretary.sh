#!/bin/bash

DIR="$(dirname "$(readlink -f "$0")")"

source $DIR/ev_bot.conf
refresh_rate=1
evs_file_read=`cat $DIR/evs.txt | cut -f1 -d"#" | sed '/^\s*$/d'`
export curl_timeout


if [ -z "$STY" ]; then
printf "Bot started in background\n"
screen -S ev_secretary_bot -X quit > /dev/null
exec screen -L -Logfile $DIR/log/$(date -I)_ev_bot.log -dm -S ev_secretary_bot /bin/bash $0
fi

sendtext() {
timeout $curl_timeout curl -X POST https://api.telegram.org/bot$api_key/sendMessage -d chat_id=$chat_id -d text="$1" >/dev/null 2>&1 ;
}

evgrep() {
ev_name=
ev_chosen=
printf "0: $command 1: $1 2: $2\n"
if ! [[ "$1" ]]; then
ev_chosen=`printf "$evs_file_read" | head -1`
elif [[ "$2" ]] && [[ "$command" =~ ^(/start|/night|/forwork)$ ]]; then
ev_name=$2
ev_chosen=`printf "$evs_file_read" | grep "$ev_name"`
elif ! [[ "$2" ]] && ! [[ "$command" =~ ^(/start|/night|/forwork)$ ]]; then
ev_name=$1
ev_chosen=`printf "$evs_file_read" | grep $ev_name | head -1`
else
ev_chosen=`printf "$evs_file_read" | head -1`
fi

printf "NAME: $ev_chosen \n"

ev_name=`printf "$ev_chosen" | awk {'print $1'}`
ev_ip=`printf "$ev_chosen" | awk {'print $2'} | head -1`
ev_full_power=`printf "$ev_chosen" | awk {'print $3'}`
ev_charger_power=`printf "$ev_chosen" | awk {'print $4'}`
ev_blocks=`printf "$ev_chosen" | awk {'print $5'}`
time_per_block=$(($ev_full_power*60/$ev_blocks/$ev_charger_power))
#printf "Time per block: $time_per_block\n"
printf "IP: $ev_ip\n"
}

time_to_seconds() {
input_time=`echo $1 | tr '[:upper:]' '[:lower:]'`

case "$input_time" in
        "") duration_seconds=$default_duration ;;
        *m|*min|*minutes) input_time=`echo $input_time | grep -Po "\\d+"` ; duration_seconds=$(($input_time*60)) ;;
        *h|*hr|*hours) input_time=`echo $input_time | grep -Po "\\d+"` ; duration_seconds=$(($input_time*3600)) ;;
        *w|*wh) input_time=`echo $input_time | grep -Po "\\d+"` ; duration_seconds=$((3600*$input_time/$ev_charger_power)) ;;
        *)
    if [[ $input_time =~ [^[:digit:]] ]]
    then
        printf "Unknown parameter"
    else
        duration_seconds=$(($time_per_block*$input_time*60))
    fi
    ;;
esac
printf "\nDuration (in seconds): $duration_seconds\n"
}

status() {
power=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Power%20 | jq -r .POWER`
energy_full_info=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Status%208 | jq .StatusSNS.ENERGY`
today_power=`printf "$energy_full_info" | jq .Today`
yesterday_power=`printf "$energy_full_info" | jq .Yesterday`
total_power=`printf "$energy_full_info" | jq .Total`
current_power=`printf "$energy_full_info" | jq .Power`

printf "EV: $ev_name\n"
printf "Power is: $power\n"

if [[ "$power" == "ON" ]] || [[ "$power" == "OFF" ]]; then
timer1=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Timer1 | jq '.Timer1 | select(.Enable == 1) | select(.Action == 1)' | jq -r .Time`
timer2=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Timer2 | jq '.Timer2 | select(.Enable == 1) | select(.Action == 1)' | jq -r .Time`
timer3=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Timer3 | jq '.Timer3 | select(.Enable == 1) | select(.Action == 0)' | jq -r .Time`
timer4=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Timer4 | jq '.Timer4 | select(.Enable == 1) | select(.Action == 0)' | jq -r .Time`
printf "Schedule time:\nStart: $timer1 $timer2\nStop: $timer3 $timer4\n"

else
printf "Can Not connect to the device\n"
fi

printf "\nPower Status:\nCurrent Power: $current_power W\nToday Power: $today_power KWh\nYesterday Power: $yesterday_power KWh\nTotal Power: $total_power KWh\n"
}

setzero() {
timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=EnergyTotal%200
timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=EnergyToday%200
timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=EnergyYesterday%200
}

clear() {
jq_payload_end="{\"Enable\":0,\"Mode\":0,\"Time\":\"0\",\"Window\":0,\"Days\":\"1111111\",\"Repeat\":0,\"Output\":1,\"Action\":0}"
jq_payload_end_encoded=`printf "%s" $jq_payload_end | jq -sRr @uri`
timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Timer1%20$jq_payload_end_encoded
timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Timer2%20$jq_payload_end_encoded
timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Timer3%20$jq_payload_end_encoded
timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Timer4%20$jq_payload_end_encoded
}


help_section="
/help - Prints this text
/start - starts charging
Valid inputs for /start:
/start - if no value is set, will be used default: $default_duration
/start 4 - charges 4 blocks (roughly calculated)
/start 2000wh - charge 2000wh energy (time-calculated)
/start 60m - charge for 60minutes
/start 1h - charge for 1hour
/night - same as /start - but starts charging on night tariff. Calculates to be in the last hours
/forwork - same as night, but different start-end time: $work_from_to
/allnight - charging hours: $night_from_to
/stop - stops charging
/clear - clears all timers
/status - shows the current power status
/checkclock - check sonoff time
/updateclock - update sonoff time
/custom1 - running custom script (/custom2 amd /custom3 also available)
"

date -Is
timeout $curl_timeout curl --silent https://api.telegram.org/bot$api_key/getMe | jq
username=`timeout $curl_timeout curl --silent https://api.telegram.org/bot$api_key/getMe | jq -M -r .result.username`

while [ 1 ]
do

curr_message=`timeout $curl_timeout curl --silent -s "https://api.telegram.org/bot$api_key/getUpdates?timeout=600&offset=$update_id"`
last_upd_id=`printf "$curr_message" |  jq '.result | .[] | .update_id' | tail -1`

if [[ $update_id -le $last_upd_id ]]; then
update_id=$((last_upd_id+1))

curr_message_text=`printf "$curr_message" | jq -r '.result | .[].message.text' | tail -1`

if [[ "$curr_message_text" ]]; then
printf "$(date -Is) Message_received: $curr_message_text\n"
# clear last message
curl -s "https://api.telegram.org/bot$api_key/getUpdates?offset=$update_id"  >/dev/null 2>&1
fi

command=`echo $curr_message_text | grep -o '\/.*' | awk {'print $1'} | sed "s|@$username||g"`
arg=`echo $curr_message_text | awk {'print $2" "$3" "$4'}`

evgrep $arg

case "$command" in
	("") ;;
	("/test") result="test PASS!" ;;
        ("/help") result="$help_section" ;;
	("/start") time_to_seconds $arg ; $DIR/start.sh $ev_ip $duration_seconds ; sleep 2 ; result=`status` ;;
	("/night") time_to_seconds $arg ; $DIR/night_start.sh $night_from_to $ev_ip $duration_seconds ; sleep 2 ; result=`status` ;;
        ("/forwork") time_to_seconds $arg ; $DIR/night_start.sh $work_from_to $ev_ip $duration_seconds ; sleep 2 ; result=`status`;;
        ("/allnight") $DIR/night_start.sh $night_from_to $ev_ip ; sleep 2 ; result=`status`;;
        ("/stop") result=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Power%200` ;;
        ("/clear") clear ; result=`status` ;;
        ("/status") result=`status` ;;
	("/checkclock") result=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=Time%201 | jq -r .[]`;;
        ("/updateclock") pc_date=`date +"%:z"` result=`timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=timezone%20$pc_date`;;
        ("/setzero") result=`printf "Total: $(timeout $curl_timeout curl --silent http://$ev_ip/cm?cmnd=EnergyTotal | jq .EnergyTotal.Total)\n" ; setzero ` ;;
        ("/custom1") result=`$DIR/custom_scripts/custom1.sh` ;;
        ("/custom2") result=`$DIR/custom_scripts/custom2.sh` ;;
        ("/custom3") result=`$DIR/custom_scripts/custom3.sh` ;;
	(*) result="Unknown command!" ;;
esac

if [[ "$result" ]]; then
printf "\nResult:\n$result"
sendtext "$result"
fi

printf "\n\n"
fi

sleep $refresh_rate
done

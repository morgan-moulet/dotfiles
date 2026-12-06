# Compact login MOTD greeting for Homelab & Dev hosts.
# Displays only on login shells outside of tmux/screen, or when called with --force/-f.

function fish_greeting --description "Display a compact system summary at login"
    if not contains -- --force $argv; and not contains -- -f $argv
        if not status is-login; or set -q TMUX; or set -q STY
            return
        end
    end

    # Plain ASCII fallback for linux console / dumb / vt100 terminals
    set -l is_plain 0
    if test "$TERM" = "linux" -o "$TERM" = "dumb" -o "$TERM" = "vt100"
        set is_plain 1
    end

    set -l box_top "╭─"
    set -l box_mid "│ "
    set -l box_end "╰─"
    set -l sep " · "
    set -l deg "°C"
    set -l warn_icon "⚠ "
    if test $is_plain -eq 1
        set box_top "+-"
        set box_mid "| "
        set box_end "+-"
        set sep " | "
        set deg "C"
        set warn_icon "[!] "
    end

    # Colors (Catppuccin-inspired palette matching config.fish)
    set -l c_border (set_color 6c7086)
    set -l c_host (set_color --bold 89dceb)
    set -l c_muted (set_color a6adc8)
    set -l c_label (set_color cba6f7)
    set -l c_val (set_color cdd6f4)
    set -l c_ok (set_color a6e3a1)
    set -l c_warn (set_color f9e2af)
    set -l c_crit (set_color --bold f38ba8)
    set -l c_reset (set_color normal)

    # 1. Identity & OS
    set -l host (hostname -s 2>/dev/null; or hostname)
    set -l os_name "Linux"
    if test -r /etc/os-release
        set -l pretty (string match -r -g '^PRETTY_NAME="?([^"]+)"?' < /etc/os-release)
        if test -n "$pretty"
            set os_name (string replace -r ' GNU/Linux' '' -- "$pretty")
        end
    end
    set -l kernel (uname -r | string replace -r '\+.*' '')

    # 2. Uptime (from /proc/uptime)
    set -l uptime_str "unknown"
    if test -r /proc/uptime
        set -l up_vals (awk '{u=int($1); printf "%d %d %d", int(u/86400), int((u%86400)/3600), int((u%3600)/60)}' /proc/uptime)
        set -l up_parts (string split " " -- "$up_vals")
        set -l days $up_parts[1]
        set -l hours $up_parts[2]
        set -l mins $up_parts[3]
        if test $days -gt 0
            set uptime_str (printf "%dd %dh" $days $hours)
        else if test $hours -gt 0
            set uptime_str (printf "%dh %dm" $hours $mins)
        else
            set uptime_str (printf "%dm" $mins)
        end
    end

    set -l ssh_badge ""
    if set -q SSH_CONNECTION; or set -q SSH_CLIENT
        set ssh_badge "$sep$c_warn""SSH$c_reset"
    end

    # 3. Primary LAN IP
    set -l lan_ip ""
    if type -q ip
        set lan_ip (ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}')
        if test -z "$lan_ip"
            set lan_ip (ip -4 -o addr show scope global 2>/dev/null | awk 'NR==1{split($4,a,"/"); print a[1]}')
        end
    end
    if test -z "$lan_ip"
        set lan_ip "offline"
    end

    # 4. Resources: Load, CPU Temp, RAM, Disk
    set -l load_str ""
    if test -r /proc/loadavg
        set load_str (awk '{print $1, $2, $3}' /proc/loadavg)
    end

    set -l temp_str ""
    for tz in (command find /sys/class/thermal/ -maxdepth 1 -name 'thermal_zone*' 2>/dev/null)
        if test -r "$tz/type" -a -r "$tz/temp"
            set -l tz_type (command cat "$tz/type" 2>/dev/null)
            if string match -qr 'x86_pkg_temp|k10temp|coretemp' -- "$tz_type"
                set -l raw_t (command cat "$tz/temp" 2>/dev/null)
                if string match -qr '^[0-9]+$' -- "$raw_t"; and test "$raw_t" -gt 0
                    set -l c_t (math --scale=0 "$raw_t / 1000")
                    set -l tc $c_ok
                    if test $c_t -ge 80
                        set tc $c_crit
                    else if test $c_t -ge 65
                        set tc $c_warn
                    end
                    set temp_str "$tc$c_t$deg$c_reset"
                    break
                end
            end
        end
    end

    set -l ram_str ""
    if test -r /proc/meminfo
        set -l mem_parts (awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if(t>0){u=t-a; printf "%.1f/%.1f %d", u/1048576, t/1048576, (u*100)/t}}' /proc/meminfo)
        if test -n "$mem_parts"
            set -l mem_vals (string split " " -- "$mem_parts")
            set -l mem_pct $mem_vals[2]
            set -l mc $c_ok
            if test $mem_pct -ge 85
                set mc $c_crit
            else if test $mem_pct -ge 70
                set mc $c_warn
            end
            set ram_str "$c_val$mem_vals[1] GiB $mc($mem_pct%)$c_reset"
        end
    end

    set -l disk_str ""
    set -l disk_pct (command df -P / 2>/dev/null | awk 'NR==2{gsub(/%/,"",$5); print $5}')
    if string match -qr '^[0-9]+$' -- "$disk_pct"
        set -l dc $c_ok
        if test $disk_pct -ge 85
            set dc $c_crit
        else if test $disk_pct -ge 70
            set dc $c_warn
        end
        set disk_str "$c_val/ $dc$disk_pct%$c_reset"
    end

    # 5. Homelab Stack: Docker, Tmux, Reboot-required
    set -l stack_items

    if type -q docker
        set -l sock "/var/run/docker.sock"
        if set -q DOCKER_HOST
            set sock (string replace -r '^unix://' '' -- "$DOCKER_HOST")
        end
        if test -S "$sock" -a -r "$sock" -a -w "$sock"
            set -l docker_args ps -a --format '{{.State}} {{.Status}}'
            set -l d_out
            if type -q timeout
                set d_out (command timeout 2 docker $docker_args 2>/dev/null)
            else
                set d_out (command docker $docker_args 2>/dev/null)
            end
            if test $status -eq 0
                set -l d_counts (printf '%s\n' $d_out | awk '
                    BEGIN {r=0; u=0; s=0}
                    /^running/ {r++}
                    /\(unhealthy\)/ {u++}
                    /^(exited|dead)/ {s++}
                    END {printf "%d %d %d", r, u, s}
                ')
                if test -n "$d_counts"
                    set -l dc (string split " " -- "$d_counts")
                    set -l d_msg "$c_ok$dc[1] up$c_reset"
                    if test $dc[2] -gt 0
                        set d_msg "$d_msg, $c_crit$dc[2] unhealthy$c_reset"
                    end
                    if test $dc[3] -gt 0
                        set d_msg "$d_msg, $c_muted$dc[3] stopped$c_reset"
                    end
                    set -a stack_items "Docker $d_msg"
                end
            end
        end
    end

    if type -q tmux
        set -l tmux_n (tmux list-sessions 2>/dev/null | count)
        if test $tmux_n -gt 0
            set -l noun "session"
            if test $tmux_n -gt 1
                set noun "sessions"
            end
            set -a stack_items "Tmux $c_warn$tmux_n $noun$c_reset"
        end
    end

    if test -f /var/run/reboot-required
        set -a stack_items "$c_crit$warn_icon""Reboot required$c_reset"
    end

    # 6. Render compact paragraph
    echo ""
    echo "$c_border$box_top$c_reset $c_host$host$c_reset$c_muted$sep$os_name ($kernel)$sep""up $uptime_str$c_reset$ssh_badge"
    echo "$c_border$box_mid$c_reset $c_label""Net  :$c_reset $c_val$lan_ip$c_reset"

    set -l res_parts
    test -n "$load_str"; and set -a res_parts "Load $c_val$load_str$c_reset"
    test -n "$temp_str"; and set -a res_parts "Temp $temp_str"
    test -n "$ram_str"; and set -a res_parts "RAM $ram_str"
    test -n "$disk_str"; and set -a res_parts "Disk $disk_str"
    set -l res_line (string join "$c_muted$sep$c_reset" -- $res_parts)

    if test (count $stack_items) -gt 0
        echo "$c_border$box_mid$c_reset $c_label""Res  :$c_reset $res_line"
        set -l stack_line (string join "$c_muted$sep$c_reset" -- $stack_items)
        echo "$c_border$box_end$c_reset $c_label""Stack:$c_reset $stack_line"
    else
        echo "$c_border$box_end$c_reset $c_label""Res  :$c_reset $res_line"
    end
    echo ""
end

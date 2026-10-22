#!/usr/bin/env bash
# Claude Code status line: PR title or branch │ 5h usage │ weekly usage.
# Each usage is a bar, the percent used, and the time until that limit resets.
# Reads the status line JSON from stdin, prints one line.

input=$(cat)

dir=$(jq -r '.workspace.current_dir // .cwd' <<<"$input")
five_pct=$(jq -r '.rate_limits.five_hour.used_percentage // empty' <<<"$input")
five_reset=$(jq -r '.rate_limits.five_hour.resets_at // empty' <<<"$input")
week_pct=$(jq -r '.rate_limits.seven_day.used_percentage // empty' <<<"$input")
week_reset=$(jq -r '.rate_limits.seven_day.resets_at // empty' <<<"$input")

branch_icon=$'\ue0a0' pr_icon=$'\uf407' dim=$'\e[2m' reset=$'\e[0m' magenta=$'\e[35m'
sep=" ${dim}│${reset} "

# Green < 50%, yellow < 80%, red otherwise.
pct_color() {
	local p=${1%.*}
	if ((p < 50)); then printf '\e[32m'; elif ((p < 80)); then printf '\e[33m'; else printf '\e[31m'; fi
}

# 4 braille cells of 6 dots each = 24 steps, so one dot is 1/24 of the limit.
# Dots fill the left column top-down, then the right column. Unused cells are
# gray; a partial cell keeps the bar color since a cell takes only one color.
bar() {
	local cells=(⠁ ⠃ ⠇ ⠏ ⠟ ⠿) gray=$'\e[90m' steps i n
	steps=$(awk -v p="$1" 'BEGIN { printf "%.0f", p * 24 / 100 }')
	((steps > 24)) && steps=24
	for ((i = 0; i < 4; i++)); do
		n=$((steps - i * 6))
		((n <= 0 && n > -6)) && printf '%s' "$gray"
		if ((n > 0 && n < 6)); then
			printf '%s' "${cells[n - 1]}"
		else
			printf '⠿'
		fi
	done
}

until_reset() {
	local secs=$(($1 - $(date +%s)))
	((secs < 0)) && secs=0
	if ((secs >= 86400)); then
		printf '%dd%dh' $((secs / 86400)) $((secs % 86400 / 3600))
	else
		printf '%dh%02dm' $((secs / 3600)) $((secs % 3600 / 60))
	fi
}

parts=()

if branch=$(git -C "$dir" --no-optional-locks branch --show-current 2>/dev/null) && [[ -n $branch ]]; then
	# `gh pr view` hits the network, so the title is cached per repo+branch and
	# refreshed in the background; the status line never waits on it.
	repo=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)
	cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline"
	cache="$cache_dir/$(printf '%s:%s' "$repo" "$branch" | md5sum | cut -d' ' -f1)"
	if [[ ! -f $cache ]] || (($(date +%s) - $(stat -c %Y "$cache") > 300)); then
		mkdir -p "$cache_dir"
		touch "$cache"
		(cd "$dir" && timeout 10 gh pr view --json title -q .title >"$cache.tmp" 2>/dev/null
			mv "$cache.tmp" "$cache") &>/dev/null &
		disown
	fi
	title=$(<"$cache")
	if [[ -n $title ]]; then
		parts+=("${magenta}${pr_icon} ${title}${reset}")
	else
		parts+=("${magenta}${branch_icon} ${branch}${reset}")
	fi
fi

if [[ -n $five_pct ]]; then
	part="$(pct_color "$five_pct")$(bar "$five_pct")${reset} $(printf '%.0f' "$five_pct")%"
	[[ -n $five_reset ]] && part+=" ${dim}$(until_reset "$five_reset")${reset}"
	parts+=("$part")
fi
if [[ -n $week_pct ]]; then
	part="$(pct_color "$week_pct")$(bar "$week_pct")${reset} $(printf '%.0f' "$week_pct")%"
	[[ -n $week_reset ]] && part+=" ${dim}$(until_reset "$week_reset")${reset}"
	parts+=("$part")
fi

out=
for part in "${parts[@]}"; do
	out+="${out:+$sep}${part}"
done
printf '%s\n' "$out"

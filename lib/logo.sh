#!/usr/bin/env bash
# The big Dominara logo for the terminal (like the banner on GitHub): block letters in a teal-to-violet gradient, the slogan, the three words, and the licence.
# Needs lib/tui.sh (it is loaded from there) and lib/brand.sh. Draws only on a real terminal that can show it; everywhere else (a pipe, --plain, NO_COLOR, a
# non-UTF-8 locale, a window under 70 columns) it prints a short plain version, so logs and scripts stay clean.
#   tui_logo        the full logo, the slogan, the three words and the licence line
#   tui_licence     just the licence line
HS_LOGO_ROWS=(
  '██████╗  ██████╗ ███╗   ███╗██╗███╗   ██╗ █████╗ ██████╗  █████╗ '
  '██╔══██╗██╔═══██╗████╗ ████║██║████╗  ██║██╔══██╗██╔══██╗██╔══██╗'
  '██║  ██║██║   ██║██╔████╔██║██║██╔██╗ ██║███████║██████╔╝███████║'
  '██║  ██║██║   ██║██║╚██╔╝██║██║██║╚██╗██║██╔══██║██╔══██╗██╔══██║'
  '██████╔╝╚██████╔╝██║ ╚═╝ ██║██║██║ ╚████║██║  ██║██║  ██║██║  ██║'
  '╚═════╝  ╚═════╝ ╚═╝     ╚═╝╚═╝╚═╝  ╚═══╝╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝'
)
HS_LOGO_WIDTH=65

# _logo_rgb COLUMN: the gradient colour of one column of the logo (teal 45,212,191 to violet 139,92,246), as an escape. Truecolor when the terminal says so.
_logo_rgb() {
  local col="$1" w="$HS_LOGO_WIDTH" r g b idx
  if [ "${TUI_COLORS:-0}" = 0 ]; then return 0; fi
  case "${COLORTERM:-}" in
    *truecolor*|*24bit*)
      r=$((45 + (139-45) * col / w)); g=$((212 + (92-212) * col / w)); b=$((191 + (246-191) * col / w))
      printf '\033[38;2;%d;%d;%dm' "$r" "$g" "$b" ;;
    *) if [ "$TUI_COLORS" = 256 ]; then
         local -a pal=(49 43 43 37 74 68 62 99 99 135); idx=$((col * ${#pal[@]} / w)); [ "$idx" -lt "${#pal[@]}" ] || idx=$((${#pal[@]}-1))
         printf '\033[38;5;%dm' "${pal[idx]}"
       else printf '\033[36m'; fi ;;
  esac
}
# tui_licence: who owns it and under which licence (small, dim)
tui_licence() {
  local c="(c)" dot="-"; [ "${TUI_UNICODE:-0}" = 1 ] && { c="©"; dot="·"; }
  printf '%s%s %s  %s  %s%s\n' "$(tui_c dim)" "$c" "${HS_BRAND_COPYRIGHT:-2026 Faraz Noor and the Dominara contributors}" "$dot" "${HS_BRAND_LICENCE:-Apache License 2.0}" "$(tui_c reset)"
}
# _logo_fits: the big logo only where it will draw well
_logo_fits() { [ "${TUI_PLAIN:-0}" = 0 ] && [ "${TUI_UNICODE:-0}" = 1 ] && [ -t 1 ] && [ "${TUI_WIDTH:-80}" -ge $((HS_LOGO_WIDTH + 4)) ]; }
tui_logo() {
  local r i ch pad t1 t2 t3 reset slogan="${HS_BRAND_SLOGAN:-Your domain. Your rules.}"
  if ! _logo_fits; then
    printf '%s  %s\n' "${HS_BRAND_NAME:-Dominara}" "$slogan"
    printf 'SELF-HOSTED / SELF-GOVERNED / SELF-RELIANT\n'
    printf '(c) %s  -  %s\n' "${HS_BRAND_COPYRIGHT:-2026 Faraz Noor and the Dominara contributors}" "${HS_BRAND_LICENCE:-Apache License 2.0}"
    return 0
  fi
  reset="$(tui_c reset)"; pad=$(( (TUI_WIDTH - HS_LOGO_WIDTH) / 2 )); [ "$pad" -ge 0 ] || pad=0; [ "$pad" -le 6 ] || pad=6
  printf '\n'
  for r in "${HS_LOGO_ROWS[@]}"; do
    printf '%*s' "$pad" ''
    for ((i=0; i<${#r}; i++)); do
      ch="${r:i:1}"
      if [ "$ch" = " " ]; then printf ' '; else printf '%s%s' "$(_logo_rgb "$i")" "$ch"; fi
    done
    printf '%s\n' "$reset"
  done
  printf '\n%*s%s⬢  %s%s\n' "$pad" '' "$(tui_c bold)" "$slogan" "$reset"
  if [ "$TUI_COLORS" = 256 ]; then t1=$'\033[38;5;43m'; t2=$'\033[38;5;135m'; t3=$'\033[38;5;214m'; else t1=$'\033[32m'; t2=$'\033[35m'; t3=$'\033[33m'; fi
  [ "$TUI_COLORS" != 0 ] || { t1=""; t2=""; t3=""; }
  printf '%*s%s●%s SELF-HOSTED   %s●%s SELF-GOVERNED   %s●%s SELF-RELIANT\n' "$pad" '' "$t1" "$reset" "$t2" "$reset" "$t3" "$reset"
  printf '\n%*s' "$pad" ''; tui_licence
  printf '\n'
}

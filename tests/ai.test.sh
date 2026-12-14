#!/usr/bin/env bash
# lib/ai.sh and `probe.sh --ai`: is this computer a good place for AI, and what to buy first if not. The machines are saved ones (tests/fixtures/machines/*);
# the ai-* ones are SIMULATED (made up to cover a case, not captured from a real computer), the others are saved from real kinds of machine.
# The most important test here is the one that says it never blocks anything.
. "$(dirname "$0")/lib.sh"
FX="$TESTS_DIR/fixtures/machines"
PR() { local m="$1"; shift; run bash "$REPO/scripts/probe.sh" --root "$FX/$m/root" --fixture "$FX/$m" "$@"; }
# AI machine: the assessment, as decisions (LEVEL|ID|TEXT|EFFECT), through the probe's facts
AI() { local m="$1"; run bash -c '. "$1/lib/probe.sh"; . "$1/lib/ai.sh"; HS_PROBE_ROOT="$2/root" HS_PROBE_FIXTURE="$2" hs_probe_facts | hs_ai_assess' _ "$REPO" "$FX/$m"; }

# ---- the new facts ----
test_a_tower_with_free_slots_is_read_as_upgradable() {
  PR ai-tower-gpu-slot --facts; assert_out "CHASSIS=tower"; assert_out "RAM_SLOTS_FREE=2"; assert_out "RAM_MAX_GB=32"; assert_out "PCIE_X16_FREE=yes"; assert_out "GPU_VRAM_MB=unknown"
  PR ai-tower-ram-only --facts; assert_out "RAM_SLOTS_FREE=2"; assert_out "PCIE_X16_FREE=no"
}
test_what_needs_administrator_rights_is_unknown_never_guessed() {
  PR ai-tower-unknown --facts; assert_out "CHASSIS=tower"; assert_out "RAM_SLOTS_FREE=unknown"; assert_out "RAM_MAX_GB=unknown"; assert_out "PCIE_X16_FREE=unknown"
  PR elitedesk-before --facts; assert_out "RAM_SLOTS_FREE=unknown"; assert_out "PCIE_X16_FREE=unknown"; assert_out "CHASSIS=unknown"
}
test_video_memory_is_read_from_nvidia_and_from_the_amd_driver_and_is_unknown_otherwise() {
  PR ai-gpu-8gb --facts; assert_out "GPU_VRAM_MB=8192"; PR ai-gpu-24gb --facts; assert_out "GPU_VRAM_MB=24576"
  PR ai-amd-card --facts; assert_out "GPU_VRAM_MB=16368"; PR old-pc --facts; assert_out "GPU_VRAM_MB=unknown"
}
test_a_virtual_machine_and_a_laptop_are_named_as_such() {
  PR vm-small --facts; assert_out "CHASSIS=vm"; PR ai-laptop --facts; assert_out "CHASSIS=laptop"; PR ai-weak-mini --facts; assert_out "CHASSIS=compact"
}

# ---- the verdicts ----
test_a_big_nvidia_card_is_a_good_place_for_ai_and_needs_no_shopping_list() {
  AI ai-gpu-24gb; assert_out "ok|ai-verdict|This computer is a good place for AI"; assert_not_out "BUY FIRST"; assert_not_out "ai-target"
}
test_an_8_gb_card_runs_medium_models_and_is_reasonable() {
  AI ai-gpu-8gb; assert_out "ok|ai-gpu|An NVIDIA graphics card with about 8 GB"; assert_out "ok|ai-verdict|This computer is a reasonable place for AI"
}
test_a_card_from_another_maker_is_not_counted_because_only_nvidia_is_verified() {
  AI ai-amd-card; assert_out "this project has only verified NVIDIA cards for AI"; assert_not_out "on the card"
}
test_a_twelve_gb_computer_without_a_card_is_weak_and_the_wizard_is_told_to_ask() {
  AI ai-weak-mini; assert_out "warn|ai-verdict|This computer is a weak place for AI"; assert_out "|offer:ai-skip"
}
test_a_small_machine_is_not_the_right_one_and_the_reason_is_given() {
  AI ai-tower-unknown; assert_out "not the right machine for AI: the current estimate does not leave enough memory for even a small model"; assert_out "offer:ai-skip"
  AI vm-small; assert_out "not the right machine for AI"; assert_out "This is a virtual machine"; assert_out "Give this virtual machine more memory"
}

# ---- what to buy first ----
test_with_a_free_graphics_slot_the_card_is_what_to_buy_first_then_memory() {
  AI ai-tower-gpu-slot; assert_out "BUY FIRST: an NVIDIA graphics card with 12 GB or more"; assert_out "empty full-length PCI Express slot"
  assert_out "2 memory slot(s) are empty and the board takes up to 32 GB"; assert_not_out "BUY FIRST: More memory"; assert_out "ai-target"
}
test_without_a_free_graphics_slot_memory_is_what_to_buy_first() {
  AI ai-tower-ram-only; assert_out "BUY FIRST: More memory: 2 memory slot(s) are empty"; assert_out "no empty full-length PCI Express slot"; assert_not_out "BUY FIRST: an NVIDIA"
}
test_when_the_slots_cannot_be_read_it_says_so_and_names_no_first_purchase() {
  AI ai-tower-unknown; assert_out "takes administrator rights"; assert_not_out "BUY FIRST"
}
test_a_laptop_is_told_the_practical_answer_is_another_computer() {
  AI ai-laptop; assert_out "A different computer is the practical answer"
}
test_a_small_case_is_told_about_its_memory_and_not_about_a_card() {
  AI ai-weak-mini; assert_out "A small case rarely takes a full-size graphics card"
}

# ---- it never blocks ----
test_the_assessment_never_refuses_never_drops_a_module_and_always_says_you_may_still_install() {
  local m d n=0
  for d in "$FX"/*/; do
    m="$(basename "$d")"; AI "$m"; assert_rc 0
    printf '%s\n' "$O" | grep -q '^refuse|' && _fail "$m: a refuse decision"
    printf '%s\n' "$O" | grep -q 'drop:' && _fail "$m: drops something"
    printf '%s\n' "$O" | tail -1 | grep -q '^info|ai-your-choice|This is advice, never a block' || _fail "$m: last line is not the your-choice line"
    n=$((n+1))
  done
  [ "$n" -ge 20 ] || _fail "only $n machines were checked"
}
test_the_command_prints_the_advice_and_exits_zero_even_for_the_worst_machine() {
  PR vm-small --ai; assert_rc 0; assert_out "advice only: nothing here stops you installing it"; assert_out "not the right machine for AI"
}
test_the_normal_decisions_are_not_changed_by_the_ai_advice() {
  PR ai-tower-unknown --decide; assert_not_out "ai-"; assert_not_out "offer:ai-skip"
}
test_the_reserve_can_be_changed_by_the_person() {
  run bash -c 'export HS_AI_RESERVE_MB=2048; . "$1/lib/probe.sh"; . "$1/lib/ai.sh"; HS_PROBE_ROOT="$2/root" HS_PROBE_FIXTURE="$2" hs_probe_facts | hs_ai_assess' _ "$REPO" "$FX/ai-tower-unknown"; assert_out "fits small models"
}
run_tests "$@"

#!/bin/bash
# c07 reference shell -- bash-comparison tester.
# Each case is piped, as one script, to both our shell and to bash;
# stdout, stderr, and exit status are diffed. Bash is the oracle.

set -o pipefail

pass_count=0
fail_count=0

run_case() {
    # $3 = "status_only" to skip stdout/stderr text comparison (used for
    # messages that are legitimately implementation-specific wording, e.g.
    # "command not found" -- every real shell phrases that differently).
    local label="$1"
    local script="$2"
    local mode="${3:-full}"
    local our_out our_err our_status
    local bash_out bash_err bash_status

    our_out=$(printf '%s' "$script" | ./c07shell 2>/tmp/c07_our_err)
    our_status=$?
    our_err=$(cat /tmp/c07_our_err)

    bash_out=$(printf '%s' "$script" | bash 2>/tmp/c07_bash_err)
    bash_status=$?
    bash_err=$(cat /tmp/c07_bash_err)

    local ok=1
    [[ "$our_status" == "$bash_status" ]] || ok=0
    if [[ "$mode" == "full" ]]; then
        [[ "$our_out" == "$bash_out" ]] || ok=0
    fi

    if [[ "$ok" == "1" ]]; then
        echo "PASS  $label"
        pass_count=$((pass_count + 1))
    else
        echo "FAIL  $label"
        echo "      ours : status=$our_status out=[$our_out] err=[$our_err]"
        echo "      bash : status=$bash_status out=[$bash_out] err=[$bash_err]"
        fail_count=$((fail_count + 1))
    fi
}

# --- checkpoint A: single external commands + cd/pwd/exit -------------------

run_case "echo simple"            $'echo hello\n'
run_case "echo multiple words"    $'echo one two three\n'
run_case "exit code from true propagates via bare exit" $'true\nexit\n'
run_case "exit code from false propagates via bare exit" $'false\nexit\n'
run_case "exit with explicit code" $'exit 7\n'
run_case "pwd runs"                $'pwd\n'
run_case "cd then pwd"             $'cd /tmp\npwd\n'
run_case "nonexistent command"     $'nosuchcommand123\n' status_only

# --- checkpoint C: pipes and redirections ------------------------------------

# "echo ---" tells output that reached the file from output that stayed on stdout
WORKDIR=$(mktemp -d)
run_case "2-stage pipe"           $'echo hello | tr a-z A-Z\n'
run_case "3-stage pipe"           $'printf "b\\na\\nc\\n" | sort | tr a-z A-Z\n'
run_case "redirect out"           "echo redirected > $WORKDIR/out.txt"$'\n'"echo ---"$'\n'"cat $WORKDIR/out.txt"$'\n'
run_case "redirect append"        "echo one > $WORKDIR/app.txt"$'\n'"echo two >> $WORKDIR/app.txt"$'\n'"echo ---"$'\n'"cat $WORKDIR/app.txt"$'\n'
run_case "redirect in"            "printf 'hello from file\\n' > $WORKDIR/in.txt"$'\n'"echo ---"$'\n'"cat < $WORKDIR/in.txt"$'\n'
run_case "heredoc"                $'cat << EOF\nline one\nline two\nEOF\n'
run_case "pipe combined with redirect" "echo hi | tr a-z A-Z > $WORKDIR/combo.txt"$'\n'"echo ---"$'\n'"cat $WORKDIR/combo.txt"$'\n'
rm -rf "$WORKDIR"

# --- checkpoint D: env, expansion, &&/||, subshells, wildcards ---------------

run_case "export then variable expansion" $'export FOO=bar\necho $FOO\n'
run_case "unset removes the variable"     $'export FOO=bar\nunset FOO\necho $FOO\n'
run_case "\$? reflects true"              $'true\necho $?\n'
run_case "\$? reflects false"             $'false\necho $?\n'
run_case "&& runs right side on success" $'true && echo yes\n'
run_case "&& skips right side on failure" $'false && echo yes\n'
run_case "|| skips right side on success" $'true || echo no\n'
run_case "|| runs right side on failure" $'false || echo no\n'
run_case "subshell cd does not affect parent" $'(cd /tmp)\npwd\n'
run_case "heredoc before a pipe"  $'cat << EOF | grep one\nline one\nline two\nEOF\n'
run_case "heredoc of a skipped command" $'false && cat << EOF\necho body\nEOF\necho done\n'

GLOBDIR=$(mktemp -d)
touch "$GLOBDIR/a.txt" "$GLOBDIR/b.txt"
run_case "wildcard expansion" "ls $GLOBDIR/*.txt | sort"$'\n'
run_case "a quoted wildcard stays literal" "cd $GLOBDIR"$'\n'"echo '*.txt' \"?.txt\" \\*.txt *.txt"$'\n'
run_case "double quotes keep a value from globbing" "cd $GLOBDIR"$'\n'"export X='*.txt'"$'\n'"echo \"\$X\" \$X"$'\n'
touch "$GLOBDIR/b"
run_case "a quoted - in brackets is not a range" "cd $GLOBDIR"$'\n'"echo [a'-'c] [a-c]"$'\n'
rm -rf "$GLOBDIR"

# what was quoted stays quoted until expansion has had its turn
run_case "single quotes keep \$ literal"     $'echo \'$HOME\'\n'
run_case "double quotes expand \$"           $'export X=val\necho "$X in quotes"\n'
run_case "a backslash keeps \$ literal"      $'export X=val\necho \\$X "\\$X"\n'
run_case "three kinds of quoting in one word" $'export X=val\necho a\'$X\'b"$X"\n'
run_case "a variable name stops at a quote"  $'export X=val\necho "$X"b $X\'c\'\n'

# ── libtci: a zero with precision 0 ─────────────────────────────────────────

printf_dir=$(mktemp -d)
cat > "$printf_dir/zero.c" <<'EOC'
#include "libtci.h"

int main(void)
{
    tci_printf("%.0d|%5.0x|\n", 0, 0u);
    return (0);
}
EOC
gcc -I libtci "$printf_dir/zero.c" libtci/libtci.a -o "$printf_dir/zero"
if [[ "$("$printf_dir/zero")" == "|     |" ]]; then
    echo "PASS  tci_printf prints no digits for a zero with precision 0"
    pass_count=$((pass_count + 1))
else
    echo "FAIL  tci_printf prints no digits for a zero with precision 0"
    fail_count=$((fail_count + 1))
fi
rm -rf "$printf_dir"

# ── leak report ─────────────────────────────────────────────────────────────
#
# Runs one representative invocation under valgrind. Memory your own code lost is
# a FAIL, nothing lost is a PASS: a program that leaks is a program that will
# eventually be killed by the machine it runs on, and f05 taught you to look.
#
# Leaks are split by whose code lost the memory. A loss record whose stack
# names one of your own .c files is yours. One that lives entirely inside a
# library (glibc, say) is not, and there is nothing for you to fix there.
# Memory still reachable when the program exits is not a loss. Without
# valgrind there is nothing to measure: a NOTE, neither a pass nor a fail.

leak_report() {
    local label="$1"; shift
    local log="${WORK_DIR:-/tmp}/leaks.$$.log"
    local mine=0 theirs=0 rec frames

    if ! command -v valgrind >/dev/null 2>&1; then
        printf "  ${C_BOLD}NOTE${C_RESET}  %s: valgrind is not installed, so the leak check was skipped\n" "$label"
        return 0
    fi

    valgrind --leak-check=full --show-leak-kinds=definite,indirect \
             --error-exitcode=0 --log-file="$log" "$@" >/dev/null 2>&1

    if [[ ! -s "$log" ]]; then
        printf "  ${C_BOLD}NOTE${C_RESET}  %s: valgrind produced no output, so the leak check was skipped\n" "$label"
        return 0
    fi

    # Split the log into loss records and ask, of each, whether any frame
    # points at a source file sitting in this directory.
    while IFS= read -r rec; do
        frames=$(sed -n "${rec}"',/^==[0-9]*== *$/p' "$log")
        # Every record carries valgrind's own malloc frame; that is not yours.
        # A frame is yours only if it names a source file sitting right here.
        local f owned=0
        for f in $(grep -oE '\(([A-Za-z0-9_-]+\.c):[0-9]+\)' <<<"$frames" \
                   | tr -d '()' | cut -d: -f1 | sort -u); do
            [[ "$f" == vg_replace_malloc.c ]] && continue
            [[ -f "$f" ]] && owned=1
        done
        if (( owned )); then
            mine=$((mine + 1))
            if (( mine == 1 )); then
                printf "  ${C_RED}FAIL${C_RESET}  %s — memory lost by your code:\n" "$label"
            fi
            grep -E 'bytes in [0-9,]+ blocks are (definitely|indirectly)' <<<"$frames" \
                | sed 's/^==[0-9]*== /        /'
            grep -oE '\(([A-Za-z0-9_-]+\.c:[0-9]+)\)' <<<"$frames" \
                | grep -v vg_replace_malloc | head -3 | tr -d '()' \
                | sed 's/^/          at /'
        else
            theirs=$((theirs + 1))
        fi
    done < <(grep -nE 'bytes in [0-9,]+ blocks are (definitely|indirectly) lost' "$log" | cut -d: -f1)

    if (( mine == 0 )); then
        printf "  ${C_GREEN}PASS${C_RESET}  %s — no memory lost by your code" "$label"
        if (( theirs > 0 )); then
            printf ' (%d leak(s) inside libraries you did not write)' "$theirs"
        fi
        printf '\n'
        pass_count=$((pass_count + 1))
    else
        printf '        free it, then run the tester again (valgrind --leak-check=full shows the whole story)\n'
        fail_count=$((fail_count + 1))
    fi
    rm -f "$log"
    return 0
}

echo
# Fed through process substitution, not a pipe: the right side of a pipe is a
# subshell, and the pass/fail count leak_report adds would be lost with it.
leak_report "c07shell" ./c07shell < <(printf 'echo hi\ncd /tmp\npwd\n')

echo
echo "$pass_count passed, $fail_count failed"
exit "$fail_count"

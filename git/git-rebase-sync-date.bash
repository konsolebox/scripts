#!/bin/bash

# ------------------------------------------------------------------------------
#
# git-rebase-sync-date
#
# Updates current commit's date using the last applied commit during squash or
# fixup as reference while in an interactive rebase session.
#
# Usage: git-rebase-sync-date[.bash] [options]
#
# This tool requires git, git-amend-date-using-reference and awk.
#
# It was created with the help of Google AI.
#
# Copyright (c) 2026 konsolebox
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the “Software”), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED “AS IS”, WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
# ------------------------------------------------------------------------------

[ -n "${BASH_VERSION}" ] || {
	echo "This script requires Bash."
	exit 1
}

_DRY_RUN=false
_VERBOSE=false
_VERSION=2026.12.21

function die {
	printf '%s\n' "${1-}" >&2
	exit "${2-1}"
}

function show_usage_and_exit {
	echo "Updates current commit's date using the last applied commit during squash or
fixup as reference while in an interactive rebase session.

Usage: $0 [-e|--[no-]edit]

Options:
  -e, --[no-]edit  Edit commit
  -h, --help       Show this usage info and exit
  -n, --dry-run    Don't make actual changes
  -v, --verbose    Be verbose
  -V, --version    Show version and exit" >&2

	exit 2
}

function call {
	local allow_dry_run=false

	if [[ ${1-} == --allow-dry-run ]]; then
		allow_dry_run=true
		shift
	fi

	if [[ ${_VERBOSE} == true ]]; then
		local q msg= __

		for __; do
			printf -v q %q "$__"

			if [[ $q == "$__" ]]; then
				msg+=" $__"
			elif [[ $__ == *\'* ]]; then
				msg+=" $q"
			else
				msg+=" '$__'"
			fi
		done

		printf '%s\n' "> ${msg# }" >&2
	fi

	[[ ${allow_dry_run} == true && ${_DRY_RUN} == true ]] || command "$@"
}

function main {
	local done_file forward_opts=() ref

	while [[ $# -gt 0 ]]; do
		case $1 in
		-e|--edit|--no-edit)
			forward_opts+=("$1")
			;;
		-h|--help)
			show_usage_and_exit
			;;
		-n|--dry-run)
			_DRY_RUN=true
			forward_opts+=("$1")
			;;
		-v|--verbose)
			_VERBOSE=true
			forward_opts+=("$1")
			;;
		-V|--version)
			echo "${_VERSION}"
			return 2
			;;
		-[!-][!-]*)
			set -- "${1:0:2}" "-${1:2}" "${@:2}"
			continue
			;;
		*)
			die "Unexpected option or argument: $1"
			;;
		esac

		shift
	done

	done_file=$(git rev-parse --git-path rebase-merge/done) || exit

	[[ -f ${done_file} ]] || \
		die "Not currently in an interactive rebase; file not found: ${done_file}"

	ref=$(awk '/^(squash|fixup|s|f) / { c = $2 } END { if (c) print c }' "${done_file}") || \
		die "Awk failed."

	[[ ${ref} ]] || die "No squash or fixup commit found in rebase history."

	call --allow-dry-run git-amend-date-using-reference "${forward_opts[@]}" "${ref}"
}

main "$@"

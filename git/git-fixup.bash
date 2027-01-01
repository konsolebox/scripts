#!/bin/bash

# ------------------------------------------------------------------------------
#
# git-fixup.bash
#
# Creates a fixup commit targeting the last commit of the file(s) being
# committed.  Aborts if the files have different last commits.
#
# Usage: git-fixup[.bash] [options] [--] [file...]
#
# This tool requires git.
#
# It was created with the help of Google AI.
#
# Copyright (c) 2026-2027 konsolebox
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

[ -n "${BASH_VERSION}" ] && [[ BASH_VERSINFO -ge 5 ]] || {
	echo "This script requires Bash version 5 or newer." >&2
	exit 1
}

set +m -o pipefail && shopt -s lastpipe || exit

_DRY_RUN=false
_VERBOSE=false
_VERSION=2027.01.01

function warn {
	printf 'Warning: %s\n' "${1-}" >&2
}

function die {
	printf '%s\n' "${1-}" >&2
	exit "${2-1}"
}

function get_opt_and_optarg {
	OPT=$1 OPTARG= OPTSHIFT=0

	if [[ $1 == -[!-]?* ]]; then
		OPT=${1:0:2} OPTARG=${1:2}
	elif [[ $1 == --*=* ]]; then
		OPT=${1%%=*} OPTARG=${1#*=}
	elif [[ ${2+.} ]]; then
		OPTARG=$2 OPTSHIFT=1
	else
		die "No argument specified for '$1'."
	fi

	return 0
}

function show_usage_and_exit {
	echo "Creates a fixup commit targeting the last commit of the file(s) being committed.
Aborts if the files have different last commits (unless -I is used).

Usage: $0 [options] [--] [file...]

Options:
  -a, --[no-]all     Automatic staging
  -e, --[no-]edit    Edit commit
  -h, --help         Show this usage info and exit
  -I, --interactive  Pick target commit interactively
  -l, --limit N      Max commits to show in interactive mode (default: 10)
  -n, --dry-run      Don't make actual changes
  -r, --autorebase   Run 'git rebase -i --autosquash' after committing
  -R                 Same as above but include '--autostash' as an option
  -v, --verbose      Be verbose
  -V, --version      Show version and exit" >&2

	exit 2
}

function get_command_string {
	local str= q w
	__=

	for w; do
		printf -v q %q "$w" || die "Failed to get quoted version of '$w'."

		if [[ $q == "$w" || $q == \$* || $w == *\'* ]]; then
			str+=\ $q
		else
			str+=" '$w'"
		fi
	done

	__=${str:1}
}

function call {
	local allow_dry_run=false redirections= __

	while [[ $# -gt 0 ]]; do
		case $1 in
		--allow-dry-run)
			allow_dry_run=true
			;;
		--stdout=*)
			__=${1#*=}
			redirections+=" >${__@Q}"
			;;
		--stderr=*)
			__=${1#*=}
			redirections+=" 2>${__@Q}"
			;;
		*)
			break
			;;
		esac

		shift
	done

	[[ ${_VERBOSE} == true ]] && get_command_string "$@" && printf '%s\n' "> $__" >&2
	[[ ${allow_dry_run} == true && ${_DRY_RUN} == true ]] || eval "command \"\$@\" ${redirections}"
}

function get_squash_target {
	local commit=$1 msg

	__=
	msg=$(call git show -s --format=%s "${commit}") || return
	[[ ${msg} =~ ^(fixup|squash|amend)!\ (.*) ]] || return
	__=$(call git log "${commit}^" -P --grep="^\Q${BASH_REMATCH[2]}\E" -n1 --format=%H) || return
	[[ $__ ]]
}

function resolve_base_commit {
	local commit=$1

	while get_squash_target "${commit}"; do
		commit=$__
	done

	__=${commit}
}

function pick_interactive_commit {
	local git_root=$1 limit=$2 all_exist choice date display_lines=() hash hashes=() has_history \
			log_paths=() orig_path p1 p2 path spec subject tracked_specs=()
	local -n _file_pairs=$3
	__=

	for path in "${!_file_pairs[@]}"; do
		orig_path=${_file_pairs[${path}]}
		has_history=false

		if [[ $(call git -C "${git_root}" log -n1 --format=%H -- "${path}") ]]; then
			log_paths+=("${path}")
			has_history=true
		fi

		if [[ ${orig_path} && \
				$(call git -C "${git_root}" log -n1 --format=%H -- "${orig_path}") ]]; then
			log_paths+=("${orig_path}")
			has_history=true
		fi

		if [[ ${has_history} == true ]]; then
			tracked_specs+=("${path}|${orig_path}")
		else
			warn "File has no commit history: ${path}"
		fi
	done

	[[ ${tracked_specs+.} ]] || \
		die "None of the staged files have existing commit history to fix up."

	while IFS=$'\t' read -r hash date subject; do
		all_exist=true

		for spec in "${tracked_specs[@]}"; do
			p1=${spec%%|*} p2=${spec#*|}

			if ! call --stdout=/dev/null --stderr=/dev/null git -C "${git_root}" cat-file -e \
					"${hash}:${p1}"; then
				if [[ -z ${p2} ]] || ! call --stdout=/dev/null --stderr=/dev/null git -C \
						"${git_root}" cat-file -e "${hash}:${p2}"; then
					all_exist=false
					break
				fi
			fi
		done

		[[ ${all_exist} == true ]] || continue
		hashes+=("${hash}")
		display_lines+=("${hash:0:7} (${date}) ${subject}")
		[[ ${#hashes[@]} -ge limit ]] && break
	done < <(call git -C "${git_root}" log --format=$'%H\t%cr\t%s' HEAD -- "${log_paths[@]}")

	[[ ${hashes+.} ]] || die "No valid commits found where all staged files exist."

	local COLUMNS=1 PS3="Select commit to fixup: "

	select choice in "${display_lines[@]}" "Abort"; do
		if [[ ${choice} == "Abort" ]]; then
			die "Aborted by user." 0
		elif [[ ${choice} ]]; then
			__=${hashes[REPLY - 1]}
			return 0
		else
			warn "Invalid selection. Enter a number from 1 to $(( ${#display_lines[@]} + 1 ))."
		fi
	done
}

function main {
	local all_opt=() autorebase=false autostash_opt=() base_commit commit_args=() edit_opt=() \
			entries file git_root interactive=false last_commit limit=10 orig_path path status \
			target_commit= target_commit_file= i j __
	local -A reference_files=() file_pairs=()

	while [[ $# -gt 0 ]]; do
		case $1 in
		-a|--all|--no-all)
			all_opt=("$1")
			;;
		-e|--edit|--no-edit)
			edit_opt=("$1")
			;;
		-h|--help)
			show_usage_and_exit
			;;
		-I|--interactive)
			interactive=true
			;;
		-l|--limit|--limit=*)
			get_opt_and_optarg "${@:1:2}"
			[[ ${OPTARG} =~ ^[1-9][0-9]*$ ]] || die "Option '${OPT}' requires a positive integer."
			limit=${OPTARG}
			shift "${OPTSHIFT}"
			;;
		-n|--dry-run)
			_DRY_RUN=true
			;;
		-v|--verbose)
			_VERBOSE=true
			;;
		-V|--version)
			echo "${_VERSION}"
			return 2
			;;
		-r|--autorebase)
			autorebase=true
			;;
		-R)
			autorebase=true
			autostash_opt=(--autostash)
			;;
		--)
			commit_args+=("${@:2}")
			break
			;;
		-[!-][!-]*)
			set -- "${1:0:2}" "-${1:2}" "${@:2}"
			continue
			;;
		-?*)
			die "Unexpected option: $1"
			;;
		*)
			commit_args+=("$1")
			;;
		esac

		shift
	done

	git_root=$(call git rev-parse --show-toplevel) && [[ ${git_root} ]] || \
		die "Unable to get root git directory."

	call git commit -z "${all_opt[@]}" -- "${commit_args[@]}" | readarray -td '' entries || \
		die "Failed to query reference files to commit or no files found."

	for (( i = 0, j = ${#entries[@]}; i < j; ++i )); do
		status=${entries[i]:0:2} path=${entries[i]:3}

		if [[ ${status} == [MARCD]? ]]; then
			reference_files[${path}]=.
			file_pairs[${path}]=

			if [[ ${status} == [RC]? ]]; then
				orig_path=${entries[++i]-}
				[[ ${orig_path} ]] || die "Original path not provided from git output."
				reference_files[${orig_path}]=.
				file_pairs[${path}]=${orig_path}
			fi
		fi
	done

	[[ ${file_pairs+.} ]] || die "No staged files found to use for reference."

	if [[ ${interactive} == true ]]; then
		pick_interactive_commit "${git_root}" "${limit}" file_pairs
		target_commit=$__
	else
		for file in "${!reference_files[@]}"; do
			last_commit=$(call git -C "${git_root}" log -n1 --format=%H -- "${file}") || return

			if [[ -z ${last_commit} ]]; then
				warn "File has no commit history: ${file}"
			elif [[ -z ${target_commit} ]]; then
				target_commit=${last_commit}
				target_commit_file=${file}
			elif [[ ${target_commit} != "${last_commit}" ]]; then
				die "Files have different last commits: ${target_commit_file} (${target_commit}), ${file} (${last_commit})"
			fi
		done

		[[ ${target_commit} ]] || \
			die "None of the staged files have existing commit history to fix up."
	fi

	echo "Creating fixup for ${target_commit}."
	call --allow-dry-run git commit "${all_opt[@]}" "${edit_opt[@]}" --fixup="${target_commit}" -- \
			"${commit_args[@]}" || return

	if [[ ${autorebase} == true ]]; then
		resolve_base_commit "${target_commit}"
		base_commit=$__

		if call --stdout=/dev/null --stderr=/dev/null git rev-parse --verify "${base_commit}^"; then
			call --allow-dry-run git rebase -i --autosquash "${autostash_opt[@]}" "${base_commit}^"
		else
			call --allow-dry-run git rebase -i --autosquash "${autostash_opt[@]}" --root
		fi
	fi
}

main "$@"

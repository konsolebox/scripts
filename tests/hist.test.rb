#!/usr/bin/env ruby
# frozen_string_literal: true

# ----------------------------------------------------------------------

# hist.test.rb
#
# Tests hist.baah
#
# Usage: [env TMPDIR="/tmp"] ruby hist.test.rb [path/to/hist.bash] [bash]
#
# Copyright © 2026 konsolebox
#
# Permission is hereby granted, free of charge, to any person obtaining
# a copy of this software and associated documentation files
# (the “Software”), to deal in the Software without restriction,
# including without limitation the rights to use, copy, modify, merge,
# publish, distribute, sublicense, and/or sell copies of the Software,
# and to permit persons to whom the Software is furnished to do so,
# subject to the following conditions:
#
# The above copyright notice and this permission notice shall be
# included in all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED “AS IS”, WITHOUT WARRANTY OF ANY KIND,
# EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
# MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
# IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
# CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
# TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
# SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
#
# This script was developed with the help of Grok.

# ----------------------------------------------------------------------

require 'fileutils'
require 'shellwords'
require 'test/unit'
require 'tmpdir'

SCRIPT_PATH = ARGV[0] || File.expand_path('../hist.bash', __dir__)
BASH = ARGV[1] || 'bash'
ENV['TMPDIR'] ||= '/tmp'

class TestHist < Test::Unit::TestCase
  module Helpers
    def self.included(base)
      conflict = instance_methods.find{ |m| base.superclass.method_defined?(m) }
      raise NameError, "Method already defined in #{base}: #{conflict}" if conflict
    end

    # Write a history file.  Every entry is timestamped so that
    # the script's multi-line collector works correctly.
    # An entry may be a String (single-line) or an Array of
    # strings (first element is the first line of the command,
    # remaining elements are continuations).
    def write_history(path, entries, start_ts = 1_600_000_000)
      File.open(path, 'w') do |f|
        ts = start_ts
        entries.each do |entry|
          f.puts "##{ts}"
          if entry.is_a?(Array)
            entry.each{ |line| f.puts line }
          else
            f.puts entry
          end
          ts += 100
        end
      end
    end

    # Extract the command portion from numbered output.
    # Multi-line commands keep their embedded newlines; the
    # helper joins continuation lines that lack a leading number.
    def extract_commands(output)
      result = []
      current = nil
      output.each_line do |line|
        line = line.chomp
        if line =~ /\A\s*\d+\s+(\[[^\]]+\]\s+)?(.*)\z/
          result << current if current
          current = $2
        elsif current
          current = "#{current}\n#{line}"
        else
          # Bare or unexpected line
          result << line unless line.empty?
        end
      end
      result << current if current
      result
    end
  end

  include Helpers

  class ScriptRunner
    Result = Data.define(:output, :status) do
      def success?
        status.success?
      end

      def exitstatus
        status.exitstatus
      end

      alias exit_status exitstatus
    end

    attr_reader :script_path, :script_path_escaped, :bash, :bash_escaped

    def initialize(script_path, bash)
      raise "Script doesn't exist: #{script_path}" unless File.exist?(script_path)

      @script_path = File.expand_path(script_path)
      @script_path_escaped = Shellwords.escape(@script_path)
      @bash = bash
      @bash_escaped = Shellwords.escape(bash)

      unless system("test -f #{@script_path_escaped}")
        raise "Script not found through its escaped path: #{@script_path_escaped}"
      end

      unless system("#{@bash_escaped} -c true >/dev/null 2>&1")
        raise "Bash command in escaped form fails to execute: #{@bash_escaped}"
      end
    end

    # Run the hist script.
    # @param args [Array<String>] arguments passed to the script
    # @param stdout [String, Integer] redirect or fd duplication for stdout
    # @param stderr [String, Integer] redirect or fd duplication for stderr
    # @param env [Hash] extra environment variables
    # @return [Result]
    def run(*args, **opts)
      command = [@bash_escaped, @script_path_escaped] + args.map{ |a| Shellwords.escape(a) }
      stdout, stderr = opts.values_at(:stdout, :stderr)
      command << ">#{stdout.is_a?(Integer) ? "&#{stdout}" : Shellwords.escape(stdout)}" if stdout
      command << "2>#{stderr.is_a?(Integer) ? "&#{stderr}" : Shellwords.escape(stderr)}" if stderr

      env = opts[:env] || {}
      env_prefix = env.map{ |k, v| "#{k}=#{Shellwords.escape(v)}" }.join(' ')
      full = env_prefix.empty? ? command.join(' ') : "#{env_prefix} #{command.join(' ')}"

      Result.new(`#{full}`, $?)
    end

    def run_quietly(*args, **opts)
      run(*args, stdout: '/dev/null', stderr: '/dev/null', **opts)
    end
  end

  def initialize(*args, **opts)
    super
    @runner = ScriptRunner.new(SCRIPT_PATH, BASH)
  end

  def setup
    @original_dir = Dir.pwd
    prefix = "hist.test.#{self.class.name}.#{method_name}."
    @temp_dir = Dir.mktmpdir(prefix, ENV.fetch('TMPDIR', nil))
    Dir.chdir(@temp_dir)

    @history_file = File.join(@temp_dir, 'test_history')
    write_history(@history_file, [
                    'echo hello',
                    'ls -la',
                    'echo hello',
                    'git status',
                    'echo WORLD',
                    'plain command without timestamp',
                    %w[multi line command]
                  ])
  end

  def teardown
    Dir.chdir(@original_dir)
    # FileUtils.rm_rf(@temp_dir)
  end

  # ----------------------------------------------------------------
  # Help / version / show-location
  # ----------------------------------------------------------------

  def test_help
    result = @runner.run('-h')
    assert_equal(2, result.exit_status, 'Help should exit with status 2')
    assert_match(/Shows or modifies Bash's history data/, result.output)
    assert_match(/Usage:/, result.output)
    assert_match(/--help/, result.output)
  end

  def test_version
    result = @runner.run('-V')
    assert_equal(2, result.exit_status)
    assert_match(/^\d{4}(?:[.]\d{2}){2}$/, result.output.strip)
  end

  def test_version_null
    result = @runner.run('-V', '-0')
    assert_equal(2, result.exit_status)
    assert_match(/^\d{4}(?:[.]\d{2}){2}\0$/, result.output)
  end

  def test_show_location
    result = @runner.run('-S', '-f', @history_file)
    assert_true(result.success?)
    assert_equal(@history_file, result.output.strip)
  end

  def test_show_location_null
    result = @runner.run('-S', '-0', '-f', @history_file)
    assert_true(result.success?)
    assert_equal("#{@history_file}\0", result.output)
  end

  def test_show_location_conflicts_with_keywords
    result = @runner.run('-S', 'foo', '-f', @history_file, stderr: 1)
    assert_false(result.success?)
    assert_match(/Keywords can't be specified along with the '--show-location' option/,
                 result.output)
  end

  # ----------------------------------------------------------------
  # Show all / bare / null
  # ----------------------------------------------------------------

  def test_show_all
    result = @runner.run('-f', @history_file)
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(
      ['echo hello', 'ls -la', 'echo hello', 'git status', 'echo WORLD',
       'plain command without timestamp', "multi\nline\ncommand"],
      cmds
    )
  end

  def test_bare_mode
    result = @runner.run('-b', '-f', @history_file)
    assert_true(result.success?)

    # Bare mode still prints multi-line commands with embedded newlines
    assert_equal(
      "echo hello\nls -la\necho hello\ngit status\necho WORLD\n" \
      "plain command without timestamp\nmulti\nline\ncommand\n",
      result.output
    )
  end

  def test_null_delimiter
    result = @runner.run('-0', '-b', '-f', @history_file)
    assert_true(result.success?)
    parts = result.output.split("\0")
    parts.pop if parts.last == ''

    # Multi-line command is a single null-terminated record
    assert_equal(
      ['echo hello', 'ls -la', 'echo hello', 'git status', 'echo WORLD',
       'plain command without timestamp', "multi\nline\ncommand"],
      parts
    )
  end

  # ----------------------------------------------------------------
  # Keyword filtering
  # ----------------------------------------------------------------

  def test_keyword_simple
    result = @runner.run('-f', @history_file, 'echo')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo hello', 'echo hello', 'echo WORLD'], cmds)
  end

  def test_keyword_via_option
    result = @runner.run('-f', @history_file, '-e', 'git')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['git status'], cmds)
  end

  def test_keyword_ignore_case
    result = @runner.run('-i', '-f', @history_file, 'world')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo WORLD'], cmds)
  end

  def test_keyword_regex
    result = @runner.run('-r', '-f', @history_file, 'echo.*WORLD')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo WORLD'], cmds)
  end

  def test_keyword_regex_ignore_case
    result = @runner.run('-r', '-i', '-f', @history_file, 'echo.*world')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo WORLD'], cmds)
  end

  def test_keyword_negated
    result = @runner.run('-f', @history_file, '!echo')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(
      ['ls -la', 'git status', 'plain command without timestamp', "multi\nline\ncommand"],
      cmds
    )
  end

  def test_keyword_multiple_and
    result = @runner.run('-f', @history_file, 'echo', 'hello')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo hello', 'echo hello'], cmds)
  end

  # -w is currently a no-op (not passed to gawk)
  def test_word_mode_currently_noop
    result = @runner.run('-w', '-f', @history_file, 'status')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    # Because word_mode is ignored, "status" is treated as a substring
    assert_equal(['git status'], cmds)
  end

  def test_last
    result = @runner.run('-l', '-f', @history_file, 'echo')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo WORLD'], cmds)
    result = @runner.run('-l2', '-f', @history_file, 'echo')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo hello', 'echo WORLD'], cmds)
  end

  def test_unique
    result = @runner.run('-u', '-f', @history_file, 'echo')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo hello', 'echo WORLD'], cmds)
  end

  def test_unique_with_last
    result = @runner.run('-u', '-l2', '--regex', '-f', @history_file, 'hello|ls')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo hello', 'ls -la'], cmds)
  end

  # ----------------------------------------------------------------
  # Negate mode (-n)
  # ----------------------------------------------------------------

  def test_negate_requires_keywords
    result = @runner.run('-n', '-f', @history_file, stderr: 1)
    assert_false(result.success?)
    assert_match(/Negate mode requires keywords to be specified/, result.output)
  end

  def test_negate_final
    result = @runner.run('-n', '-f', @history_file, 'echo')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(
      ['ls -la', 'git status', 'plain command without timestamp', "multi\nline\ncommand"],
      cmds
    )
  end

  def test_double_negate
    # -n is toggled; two -n cancel each other
    result = @runner.run('-n', '-n', '-f', @history_file, 'echo')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['echo hello', 'echo hello', 'echo WORLD'], cmds)
  end

  # ----------------------------------------------------------------
  # Filtering of hist / comment lines
  # ----------------------------------------------------------------

  def test_skips_hist_and_comment_lines
    write_history(@history_file, [
                    'echo keep',
                    'hist -l',
                    '# a comment that is not a timestamp',
                    '  # indented comment',
                    'hist',
                    'ls'
                  ])
    result = @runner.run('-b', '-f', @history_file)
    assert_true(result.success?)
    assert_equal("echo keep\nls\n", result.output)
  end

  # ----------------------------------------------------------------
  # Delete mode
  # ----------------------------------------------------------------

  def test_delete_requires_keywords
    result = @runner.run('-d', '-f', @history_file, stderr: 1)
    assert_false(result.success?)
    assert_match(/Delete mode requires keywords to be specified/, result.output)
  end

  def test_delete_matched
    result = @runner.run('-d', '-f', @history_file, 'echo')
    assert_true(result.success?)

    remaining = File.read(@history_file)
    assert_match(/ls -la/, remaining)
    assert_match(/git status/, remaining)
    assert_match(/plain command without timestamp/, remaining)
    assert_match(/multi\nline\ncommand/, remaining)
    refute_match(/echo hello/, remaining)
    refute_match(/echo WORLD/, remaining)
  end

  def test_delete_with_negate
    # Delete everything that does NOT contain "echo"
    result = @runner.run('-d', '-n', '-f', @history_file, 'echo')
    assert_true(result.success?)
    remaining = File.read(@history_file)
    assert_match(/echo hello/, remaining)
    assert_match(/echo WORLD/, remaining)
    refute_match(/ls -la/, remaining)
    refute_match(/git status/, remaining)
  end

  # ----------------------------------------------------------------
  # Save mode
  # ----------------------------------------------------------------

  def test_save_preserves_original_format
    # Mixed history: non-timestamped entries first, then timestamped
    # (including a multi-line command).  Both sections contain an "echo".
    File.write(@history_file, <<~HIST)
      echo no-ts one
      ls -la
      echo no-ts two
      #1600000000
      echo with-ts one
      #1600000100
      git status
      #1600000200
      multi
      line
      echo with-ts two
    HIST

    result = @runner.run('-Z', '-f', @history_file, 'echo')
    assert_true(result.success?)
    saved = File.read(@history_file)

    # Exactly the four matching entries, in original order and format
    expected = <<~HIST
      echo no-ts one
      echo no-ts two
      #1600000000
      echo with-ts one
      #1600000200
      multi
      line
      echo with-ts two
    HIST

    assert_equal(expected, saved)
  end

  def test_save_conflicts_with_delete
    result = @runner.run('-Z', '-d', '-f', @history_file, 'echo', stderr: 1)
    assert_false(result.success?)
    assert_match(/can't be specified at the same time/, result.output)
  end

  # ----------------------------------------------------------------
  # Error handling
  # ----------------------------------------------------------------

  def test_missing_history_file
    result = @runner.run('-f', '/nonexistent/path/history', stderr: 1)
    assert_false(result.success?)
    assert_match(/History file doesn't exist/, result.output)
  end

  def test_invalid_option
    result = @runner.run('--bogus', '-f', @history_file, stderr: 1)
    assert_false(result.success?)
    assert_match(/Invalid option/, result.output)
  end

  def test_conflicting_show_location_and_delete
    result = @runner.run('-S', '-d', '-f', @history_file, stderr: 1)
    assert_false(result.success?)
    assert_match(/can't be specified at the same time/, result.output)
  end

  def test_edit_requires_editor
    result = @runner.run('-E', '-f', @history_file, env: { 'EDITOR' => '' }, stderr: 1)
    assert_false(result.success?)
    assert_match(/EDITOR not specified/, result.output)
  end

  # ----------------------------------------------------------------
  # Multi-line command handling
  # ----------------------------------------------------------------

  def test_multiline_keyword_match
    result = @runner.run('-f', @history_file, 'line')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(["multi\nline\ncommand"], cmds)
  end

  def test_multiline_preserved_on_save
    result = @runner.run('-Z', '-f', @history_file, 'multi')
    assert_true(result.success?)
    content = File.read(@history_file)
    assert_match(/#\d+\nmulti\nline\ncommand/, content)
  end

  # ----------------------------------------------------------------
  # Combined options
  # ----------------------------------------------------------------

  def test_bare_unique_ignore_case
    result = @runner.run('-b', '-u', '-i', '-f', @history_file, 'ECHO')
    assert_true(result.success?)
    assert_equal("echo hello\necho WORLD\n", result.output)
  end

  def test_last_with_negate
    result = @runner.run('-l', '-n', '-f', @history_file, 'echo')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(["multi\nline\ncommand"], cmds)
  end

  def test_keyword_option_long_form
    result = @runner.run('-f', @history_file, '--keyword=git')
    assert_true(result.success?)
    cmds = extract_commands(result.output)
    assert_equal(['git status'], cmds)
  end

  def test_file_option_equals
    result = @runner.run("--file=#{@history_file}", '-b', 'ls')
    assert_true(result.success?)
    assert_equal("ls -la\n", result.output)
  end
end

#!/usr/bin/env ruby

# ----------------------------------------------------------------------

# check-ebuild-manifest
#
# Verifies Manifest consistency for one or more Gentoo ebuild packages
#
# Usage: check-ebuild-manifest[.rb] [options] [--] [path ...]
#
# This script was developed with the help of Google AI and Grok.
#
# Copyright (c) 2026 konsolebox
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

# ----------------------------------------------------------------------

# frozen_string_literal: true

require 'digest'
require 'openssl'
require 'optparse'
require 'pathname'

VERSION = '2026.12.22'

class CheckEbuildManifest
  def initialize(args)
    @args = args
    @quiet = false
  end

  private

  def err(msg)
    $stderr.puts "Error: #{msg}"
  end

  def find_repo_root
    @repo_root = Pathname.new(Dir.pwd).expand_path.ascend.find do |dir|
      (dir / 'metadata' / 'layout.conf').file? || (dir / 'profiles' / 'repo_name').file?
    end

    return if @repo_root

    raise 'Could not locate Gentoo repository root (metadata/layout.conf or profiles/repo_name).'
  end

  def load_categories
    cat_file = @repo_root / 'profiles' / 'categories'

    @categories =
      if cat_file.file?
        cat_file.readlines(chomp: true).map(&:strip).reject{ |l| l.empty? || l.start_with?('#') }
      else
        @repo_root
          .children
          .select{ |c| c.directory? && c.basename.to_s.include?('-') }
          .map{ |c| c.basename.to_s }
      end
  end

  def normalize_to_pkg_dir(path)
    return nil unless path.exist?

    curr = path.file? ? path.dirname : path

    curr.ascend do |dir|
      break if dir == @repo_root

      rel = dir.relative_path_from(@repo_root).each_filename.to_a
      return dir if rel.size == 2 && @categories.include?(rel[0]) && !dir.glob('*.ebuild').empty?
    end

    nil
  end

  def resolve_packages
    targets = @args.empty? ? [Pathname.pwd] : @args.map{ |a| Pathname.new(a) }

    @packages =
      targets.flat_map do |target|
        candidate =
          if target.absolute?
            target
          elsif (Pathname.pwd / target).exist?
            (Pathname.pwd / target).expand_path
          else
            (@repo_root / target).expand_path
          end

        if (pkg_dir = normalize_to_pkg_dir(candidate))
          [pkg_dir]
        elsif candidate.directory?
          (candidate.glob('*/*') + candidate.glob('*'))
            .select(&:directory?)
            .filter_map(&method(:normalize_to_pkg_dir))
            .uniq
        else
          err "Skipping unrecognized path: #{target}" unless @quiet
          []
        end
      end.uniq.sort

    raise 'No valid package directories found.' if @packages.empty?
  end

  def compute_hash(algo, path)
    digest =
      case algo.upcase
      when 'BLAKE2B'
        OpenSSL::Digest.new('BLAKE2b512')
      when 'SHA512'
        Digest::SHA512.new
      when 'SHA256'
        Digest::SHA256.new
      when 'WHIRLPOOL'
        OpenSSL::Digest.new('WHIRLPOOL')
      else
        raise "Unsupported hash algorithm: #{algo}"
      end

    digest.file(path).hexdigest
  end

  def unescape_path(str)
    str.gsub(/\\x([0-9a-fA-F]{2})/){ [$1.hex].pack('C') }
  end

  def strip_pgp(lines)
    return lines unless lines.first&.start_with?('-----BEGIN PGP SIGNED MESSAGE-----')

    body_start = lines.index('')
    sig_start  = lines.index{ |l| l.start_with?('-----BEGIN PGP SIGNATURE-----') }
    return lines unless body_start && sig_start

    lines[(body_start + 1)...sig_start].map{ |l| l.sub(/^- /, '') }
  end

  def package_valid?(pkg_dir)
    rel_pkg = pkg_dir.relative_path_from(@repo_root)
    manifest_path = pkg_dir / 'Manifest'

    unless manifest_path.file?
      err "FAIL: #{rel_pkg}: Missing Manifest file"
      return false
    end

    errors = []
    recorded_files = {}

    lines = strip_pgp(manifest_path.readlines(chomp: true))

    lines.each_with_index do |line, idx|
      next if line.strip.empty? || line.start_with?('#')

      tag, raw_path, size_str, *hash_pairs = line.split(/\s+/)
      next unless %w[EBUILD AUX MISC DIST].include?(tag)

      if hash_pairs.empty? || hash_pairs.size.odd?
        errors << "Line #{idx + 1}: malformed hash pairs for #{raw_path}"
        next
      end

      rel_path = unescape_path(raw_path)
      next if tag == 'DIST'

      disk_path = tag == 'AUX' ? (pkg_dir / 'files' / rel_path) : (pkg_dir / rel_path)
      recorded_files[disk_path] = tag

      unless disk_path.file?
        errors << "Missing file on disk (#{tag}): #{disk_path.relative_path_from(pkg_dir)}"
        next
      end

      if disk_path.size != Integer(size_str)
        errors << "Size mismatch for #{rel_path}: expected #{size_str}, got #{disk_path.size}"
      end

      hash_pairs.each_slice(2) do |algo, expected_hex|
        actual_hex = compute_hash(algo, disk_path)

        if actual_hex.casecmp(expected_hex) != 0
          errors << "#{algo} mismatch for #{rel_path}: expected #{expected_hex}, got #{actual_hex}"
        end
      end
    end

    pkg_dir.find do |path|
      next if path.directory? || path == manifest_path

      unless recorded_files.key?(path)
        errors << "Untracked file not in Manifest: #{path.relative_path_from(pkg_dir)}"
      end
    end

    if errors.empty?
      puts "OK: #{rel_pkg}" unless @quiet
      true
    else
      err "FAIL: #{rel_pkg}"
      errors.each{ |e| err "  - #{e}" }
      false
    end
  end

  def validate_packages
    @packages.map(&method(:package_valid?)).all? or exit 1
  end

  def parse_options
    OptionParser.new do |parser|
      def parser.options_summary(desired_gap: 2, summary_indent: 2)
        set_summary_indent(' ' * summary_indent)
        lines = summarize
        lines.pop if lines.last.strip == '--'

        min_padding = lines.filter_map do |line|
          line.match(/\A(\s*(?:-[\w-]+(?:,\s*)?)+)(\s+)(\S)/)&.[](2)&.length
        end.min

        unless min_padding.nil? || min_padding <= desired_gap
          reduce_by = min_padding - desired_gap
          lines.map!{ |e| e.sub(/ {#{reduce_by}}(?=\S)/, '') }
        end

        lines.join.chomp
      end

      parser.on('-h', '--help', 'Show this help info') do
        $stderr.puts <<~HELP
          check-ebuild-manifest #{VERSION}

          Verifies Manifest consistency for one or more Gentoo ebuild packages

          Defaults to scanning the current working directory if no paths are given

          Usage: #{File.basename($0)} [options] [path ...]

          Options:
          #{parser.options_summary}

          This tool comes with no warranty and using it means you accept the conditions
          described in the MIT license.  Please read the tool's source code or see
          https://mit-license.org/ for details.
        HELP

        exit 2
      end

      parser.on('-q', '--quiet', 'Only report failures') do
        @quiet = true
      end

      parser.on('-V', '--version', 'Show version') do
        puts VERSION
        exit 2
      end

      parser.on('--') do
        parser.terminate
      end
    end.parse!(@args)
  end

  def logic_error?(error)
    case error
    when NameError, NoMethodError, ArgumentError, ScriptError
      true
    when StandardError
      false
    else
      true
    end
  end

  def compose_exception_message(ex)
    message = []

    if logic_error?(ex)
      message << ex.backtrace_locations.first.path rescue nil
      message << ex.backtrace_locations.first.lineno rescue nil
    end

    message << ex.message.sub(/./, &:upcase)
    message.compact.join(': ')
  end

  public

  def run
    parse_options
    find_repo_root
    load_categories
    resolve_packages
    validate_packages
  rescue SystemExit
    raise
  rescue Interrupt
    err 'SIGINT caught.'
    exit 1
  rescue Exception => ex
    raise ex if logic_error?(ex)

    err compose_exception_message(ex)
    exit 1
  end
end

CheckEbuildManifest.new(ARGV).run

#!/usr/bin/env python3
"""Compile lexicons/daily.tsv and lexicons/tech.tsv into Rime dictionaries."""

from __future__ import annotations

import argparse
import os
import re
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path


LEXICON_SPECS = (
    ("daily", "yeecean_daily", "daily.tsv", "gaboolic/rime-frost (GPL-3) and original additions"),
    ("tech", "yeecean_tech", "tech.tsv", "original additions"),
)
UPSTREAM_SUBDICTS = ("8105", "base", "ext", "tencent", "others")
PINYIN_RE = re.compile(r"^[a-z]+(?: [a-z]+)*$")
VERSION_RE = re.compile(r"^[A-Za-z0-9.+:~_-]+$")
WEIGHT_RE = re.compile(r"^(?:[2-9][0-9]|100)$")


class LexiconError(Exception):
    pass


@dataclass(frozen=True)
class Entry:
    word: str
    pinyin: str
    weight: int
    line_number: int


def is_cjk_character(char: str) -> bool:
    codepoint = ord(char)
    return (
        0x3007 == codepoint
        or 0x3400 <= codepoint <= 0x4DBF
        or 0x4E00 <= codepoint <= 0x9FFF
        or 0xF900 <= codepoint <= 0xFAFF
        or 0x20000 <= codepoint <= 0x2EBEF
        or 0x30000 <= codepoint <= 0x323AF
    )


def validate_entry(entry: Entry, source_name: str) -> None:
    location = f"{source_name}:{entry.line_number}"
    if not entry.word:
        raise LexiconError(f"{location}: 词条为空")
    if entry.word != entry.word.strip() or any(ch.isspace() for ch in entry.word):
        raise LexiconError(f"{location}: 词条不能包含空白或首尾空白：{entry.word!r}")
    if any(ord(ch) < 0x20 or ord(ch) == 0x7F for ch in entry.word):
        raise LexiconError(f"{location}: 词条包含控制字符")
    if not any(is_cjk_character(ch) for ch in entry.word):
        raise LexiconError(f"{location}: 词条必须包含中文汉字：{entry.word!r}")
    if not PINYIN_RE.fullmatch(entry.pinyin):
        raise LexiconError(
            f"{location}: 拼音必须为无声调小写字母并以单个空格分隔：{entry.pinyin!r}"
        )
    if all(is_cjk_character(ch) for ch in entry.word):
        syllables = entry.pinyin.count(" ") + 1
        if syllables != len(entry.word):
            raise LexiconError(
                f"{location}: 拼音音节数 {syllables} 与汉字数 {len(entry.word)} 不一致：{entry.word}"
            )
    if not 20 <= entry.weight <= 100:
        raise LexiconError(f"{location}: 权重必须在 20~100：{entry.weight}")


def parse_lexicon(path: Path) -> list[Entry]:
    try:
        raw = path.read_bytes()
    except FileNotFoundError as exc:
        raise LexiconError(f"缺少词表文件：{path}") from exc
    if raw.startswith(b"\xef\xbb\xbf"):
        raise LexiconError(f"{path}: 不允许 UTF-8 BOM")
    if b"\r" in raw:
        raise LexiconError(f"{path}: 必须使用 LF 换行，检测到 CR")
    if not raw:
        raise LexiconError(f"{path}: 词表为空")
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise LexiconError(f"{path}: 不是有效的 UTF-8：{exc}") from exc

    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    entries: list[Entry] = []
    seen_lines: dict[str, int] = {}

    for line_number, line in enumerate(lines, start=1):
        if line == "":
            raise LexiconError(f"{path}:{line_number}: 不允许空行")
        if line.startswith("#"):
            raise LexiconError(f"{path}:{line_number}: 词表无表头且不允许注释行")
        fields = line.split("\t")
        if len(fields) != 3:
            raise LexiconError(
                f"{path}:{line_number}: 必须为三列（词条<Tab>拼音<Tab>权重），实际 {len(fields)} 列"
            )
        word, pinyin, weight_text = fields
        if not WEIGHT_RE.fullmatch(weight_text):
            raise LexiconError(
                f"{path}:{line_number}: 权重必须为 20~100 的正整数且无前导零：{weight_text!r}"
            )
        entry = Entry(word, pinyin, int(weight_text), line_number)
        validate_entry(entry, path.name)
        if word in seen_lines:
            raise LexiconError(
                f"{path}:{line_number}: 词面重复 {word!r}，首次出现于第 {seen_lines[word]} 行"
            )
        seen_lines[word] = line_number
        entries.append(entry)
    return entries


def parse_upstream_dictionary(path: Path) -> set[str]:
    try:
        raw = path.read_bytes()
    except FileNotFoundError as exc:
        raise LexiconError(f"缺少上游词典：{path}") from exc
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise LexiconError(f"{path}: 不是有效的 UTF-8：{exc}") from exc

    lines = text.splitlines()
    delimiter_index = next(
        (index for index, line in enumerate(lines) if line.strip() == "..."),
        None,
    )
    if delimiter_index is None:
        raise LexiconError(f"{path}: 未找到词典正文分隔行 ...")

    words: set[str] = set()
    for line in lines[delimiter_index + 1 :]:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        surface = line.split("\t", 1)[0].strip()
        if not surface:
            continue
        if "\t" not in line:
            surface = stripped.split()[0]
        words.add(surface)
    if not words:
        raise LexiconError(f"{path}: 正文未解析出任何词条")
    return words


def load_upstream_words(upstream_dir: Path) -> dict[str, Path]:
    if not upstream_dir.is_dir():
        raise LexiconError(f"上游暂存目录不存在：{upstream_dir}")
    sources = [("rime_ice", upstream_dir / "rime_ice.dict.yaml")]
    sources.extend(
        (name, upstream_dir / "cn_dicts" / f"{name}.dict.yaml")
        for name in UPSTREAM_SUBDICTS
    )
    words: dict[str, Path] = {}
    for _, path in sources:
        for word in parse_upstream_dictionary(path):
            words.setdefault(word, path)
    return words


def validate_version(version: str) -> str:
    if not VERSION_RE.fullmatch(version):
        raise LexiconError(f"版本字符串包含不支持的字符：{version!r}")
    return version


def render_dictionary(
    table_name: str,
    version: str,
    source_description: str,
    source_filename: str,
    entries: list[Entry],
) -> str:
    header = [
        "# Rime dictionary",
        "# encoding: utf-8",
        "#",
        f"# Compiled from lexicons/{source_filename} by scripts/compile-lexicons.py.",
        f"# Source: {source_description}.",
        "---",
        f"name: cn_dicts/{table_name}",
        f'version: "{version}"',
        "sort: by_weight",
        "...",
    ]
    body = [f"{entry.word}\t{entry.pinyin}\t{entry.weight}" for entry in entries]
    return "\n".join(header + body) + "\n"


def write_text_atomic(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temp_name = tempfile.mkstemp(
        prefix=f".{path.name}.",
        suffix=".tmp",
        dir=path.parent,
    )
    try:
        with os.fdopen(descriptor, "wb") as handle:
            handle.write(content.encode("utf-8"))
        os.replace(temp_name, path)
    except BaseException:
        try:
            os.unlink(temp_name)
        except FileNotFoundError:
            pass
        raise


def compile_lexicons(
    lexicons_dir: Path,
    upstream_dir: Path,
    output_dir: Path,
    version: str,
) -> dict[str, dict[str, int]]:
    version = validate_version(version)
    upstream_words = load_upstream_words(upstream_dir)
    parsed_tables: list[tuple[str, str, str, str, list[Entry]]] = []
    for stem, table_name, filename, source_description in LEXICON_SPECS:
        entries = parse_lexicon(lexicons_dir / filename)
        parsed_tables.append((stem, table_name, filename, source_description, entries))

    kept_by_table: dict[str, set[str]] = {}
    stats: dict[str, dict[str, int]] = {}
    output_dir.mkdir(parents=True, exist_ok=True)

    for stem, table_name, filename, source_description, entries in parsed_tables:
        kept: list[Entry] = []
        excluded_upstream = 0
        excluded_cross = 0
        upstream_examples: list[str] = []
        cross_examples: list[str] = []
        for entry in entries:
            if entry.word in upstream_words:
                excluded_upstream += 1
                if len(upstream_examples) < 5:
                    upstream_examples.append(entry.word)
                continue
            if any(entry.word in earlier for earlier in kept_by_table.values()):
                excluded_cross += 1
                if len(cross_examples) < 5:
                    cross_examples.append(entry.word)
                continue
            kept.append(entry)
        if not kept:
            raise LexiconError(f"词表 {filename} 过滤后为空，拒绝生成空词典")

        kept_by_table[table_name] = {entry.word for entry in kept}
        output_path = output_dir / f"{table_name}.dict.yaml"
        content = render_dictionary(
            table_name=table_name,
            version=version,
            source_description=source_description,
            source_filename=filename,
            entries=kept,
        )
        write_text_atomic(output_path, content)
        stats[table_name] = {
            "input": len(entries),
            "kept": len(kept),
            "excluded_upstream": excluded_upstream,
            "excluded_cross": excluded_cross,
        }
        print(
            f"词表 {filename} -> {output_path}: "
            f"输入 {len(entries)}，保留 {len(kept)}，"
            f"上游词面排除 {excluded_upstream}，表间词面排除 {excluded_cross}"
        )
        if upstream_examples:
            print(f"  上游重复示例：{'、'.join(upstream_examples)}")
        if cross_examples:
            print(f"  表间重复示例：{'、'.join(cross_examples)}")

    total_input = sum(item["input"] for item in stats.values())
    total_kept = sum(item["kept"] for item in stats.values())
    total_upstream = sum(item["excluded_upstream"] for item in stats.values())
    total_cross = sum(item["excluded_cross"] for item in stats.values())
    print(
        f"词表汇总：输入 {total_input}，输出 {total_kept}，"
        f"上游词面排除 {total_upstream}，表间词面排除 {total_cross}，"
        f"上游词面 {len(upstream_words)}"
    )
    return stats


def read_package_version(packaging_control: Path) -> str:
    try:
        lines = packaging_control.read_text(encoding="utf-8").splitlines()
    except FileNotFoundError as exc:
        raise LexiconError(f"缺少打包元数据：{packaging_control}") from exc
    versions = [line.split(":", 1)[1].strip() for line in lines if line.startswith("Version:")]
    if len(versions) != 1 or not versions[0]:
        raise LexiconError(f"{packaging_control}: 必须包含唯一的 Version 字段")
    return validate_version(versions[0])


def main(argv: list[str] | None = None) -> int:
    repository = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        description="Compile Yeecean daily/tech TSV lexicons into Rime dictionaries."
    )
    parser.add_argument(
        "--lexicons-dir",
        type=Path,
        default=repository / "lexicons",
        help="directory containing daily.tsv and tech.tsv",
    )
    parser.add_argument(
        "--upstream-dir",
        type=Path,
        default=repository / "upstream" / "rime-ice",
        help="directory containing upstream rime_ice.dict.yaml and cn_dicts/",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=repository / "build" / "compiled-cn_dicts",
        help="directory for yeecean_daily.dict.yaml and yeecean_tech.dict.yaml",
    )
    parser.add_argument(
        "--version",
        default=None,
        help="dictionary version (defaults to Version in packaging/control)",
    )
    args = parser.parse_args(argv)
    try:
        version = (
            validate_version(args.version)
            if args.version is not None
            else read_package_version(repository / "packaging" / "control")
        )
        compile_lexicons(
            lexicons_dir=args.lexicons_dir,
            upstream_dir=args.upstream_dir,
            output_dir=args.output_dir,
            version=version,
        )
    except LexiconError as exc:
        print(f"词表编译失败：{exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

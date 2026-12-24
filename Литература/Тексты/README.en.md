# Game text — source table for translation

[Русский](README.md) · **English**

`strings_ru.csv` contains all **story-related** text in Russian: key, ru, where, context. It was collected by a script without modifying game code (2026-10-27); the code still reads text from its original locations. Translation comes later (an `en` column will be added).

## Key format (proposal for the localization framework — to be agreed with the «Интерфейс и техника» team)
| Prefix | Source | Example |
|---|---|---|
| `npc.<id>.<name\|first\|after\|late\|rumors>.<n>` | residents (`village_quests.gd`, VILLAGERS) | `npc.horst.first.2` |
| `shop.<id>.<title\|talk>` | trading | `shop.marta.title` |
| `guide.*`, `spirit.*` | the guide and the spirit by the lantern | `spirit.lore.3` |
| `liara_house.memory.<n>.<1\|2>` | memories by Liara's house (1 — speaker, 2 — text) | `liara_house.memory.1.2` |
| `quest.<id>.<title\|offer.n\|remind.n\|steps.n.text\|props.n.label\|finish...>` | residents' quests and story quests (`chapter1`) | `quest.horst_tongs.offer.1` |
| `item.<id>.<name\|description>` | `data/items` | `item.stone_willow_sprout.name` |
| `soul.<id>.<name\|company\|memory>` | `data/souls` | `soul.soul_finn.memory` |
| `skill.<id>.<name\|description>` | `data/skills` | `skill.ghost_step.name` |
| `journal.<id>.<title\|text>` | `data/journal` | `journal.note_unsigned.text` |
| `map.<id>.title`, `map.<id>.room.<room>.<name\|note\|hint_note>` | journal maps | `map.rubezh_f1.room.gate.note` |
| `guardian.ch<N>.c<беседа>.<реплика>` | Guardian of the Crossroads (Страж Перекрёстка) | `guardian.ch1.c1.2` |
| `script.<файл>.<NNN>` | strings embedded in scripts (graph, finale, discoveries) — **temporary keys in file order**; when moved to the table, they will receive semantic keys (`velmor.step0.1`, etc.) | `script.velmor.010` |

Rules: keys are in English, with periods as separators; numbering starts at 1. Duplicate keys receive the suffix `~2`. Placeholders (`%s`) remain unchanged.

## Excluded (the «Интерфейс и техника» team's area)
Menu, settings, pause, HUD, map UI labels, cheats and input hints — strings in `scripts/ui/*`, `scripts/debug/*` and `scripts/core/*`. Combat dialogue and sounds have no text.

## Rebuild
Script: `python Tools/extract_strings.py` (rebuilds the CSV without changing game code).

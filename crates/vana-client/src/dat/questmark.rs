//! `vana-client questmark-gen`: quest and mission NPC edges for the Quest Indicator mod (LandSandBoat checkout).

use anyhow::{Context, Result};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::Path;

#[derive(Clone, Debug, Eq, PartialEq, Ord, PartialOrd, Hash)]
struct Edge {
    npc: String,
    area: u8,
    number: u32,
    role: &'static str,
    zone: Option<u16>,
}

#[derive(Clone, Debug, Eq, PartialEq, Ord, PartialOrd, Hash)]
struct MissionEdge {
    npc: String,
    log: u8,
    number: u32,
    role: &'static str,
    zone: Option<u16>,
}

pub fn generate(lsb: &Path, out: &Path, mission_out: &Path) -> Result<()> {
    let quests_lua = lsb.join("scripts/globals/quests.lua");
    let quest_ids =
        parse_quest_ids(&std::fs::read_to_string(&quests_lua).with_context(|| quests_lua.display().to_string())?);
    let zone_ids = load_zone_ids(lsb)?;
    let mut edges = BTreeSet::new();

    let quests_dir = lsb.join("scripts/quests");
    if quests_dir.is_dir() {
        walk_lua(&quests_dir, &mut |_path, text| {
            if let Some((area, number)) = parse_quest_new(text, &quest_ids) {
                collect_if_npcs(text, area, number, &zone_ids, &mut edges);
            }
        })?;
    }

    let zones_dir = lsb.join("scripts/zones");
    if zones_dir.is_dir() {
        walk_npc_scripts(&zones_dir, &quest_ids, &zone_ids, &mut edges)?;
    }

    write_lua(out, &edges)?;
    println!(
        "wrote {} ({} NPCs, {} quest edges) from {}",
        out.display(),
        edges.iter().map(|e| &e.npc).collect::<BTreeSet<_>>().len(),
        edges.len(),
        lsb.display()
    );

    let missions_lua = lsb.join("scripts/globals/missions.lua");
    let mission_ids =
        parse_mission_ids(&std::fs::read_to_string(&missions_lua).with_context(|| missions_lua.display().to_string())?);
    let mut medges = BTreeSet::new();
    let missions_dir = lsb.join("scripts/missions");
    if missions_dir.is_dir() {
        walk_lua(&missions_dir, &mut |_path, text| {
            if let Some((log, number)) = parse_mission_new(text, &mission_ids) {
                collect_mission_header_npcs(text, log, number, &mut medges);
                collect_mission_if_npcs(text, log, number, &zone_ids, &mut medges);
            }
        })?;
    }
    if zones_dir.is_dir() {
        walk_mission_npc_scripts(&zones_dir, &mission_ids, &zone_ids, &mut medges)?;
    }
    write_mission_lua(mission_out, &medges)?;
    println!(
        "wrote {} ({} NPCs, {} mission edges)",
        mission_out.display(),
        medges.iter().map(|e| &e.npc).collect::<BTreeSet<_>>().len(),
        medges.len()
    );
    Ok(())
}

/// LandSandBoat `xi.mission.log_id` → client mission log (miss00 order).
fn lsb_log_to_client(lsb: u8) -> Option<u8> {
    Some(match lsb {
        0..=3 => lsb,
        4 => 6,   // ToAU
        5 => 8,   // WoTG
        6 => 4,   // CoP
        7 => 5,   // Assault
        8 => 7,   // Campaign
        9 => 12,  // ACP
        10 => 13, // AMK
        11 => 14, // ASA
        12 => 9,  // SoA
        13 => 10, // RoV
        14 => 11, // TVR
        _ => return None,
    })
}

fn mission_lsb_log(name: &str) -> Option<u8> {
    Some(match name {
        "SANDORIA" => 0,
        "BASTOK" => 1,
        "WINDURST" => 2,
        "ZILART" => 3,
        "TOAU" => 4,
        "WOTG" => 5,
        "COP" => 6,
        "ASSAULT" => 7,
        "CAMPAIGN" => 8,
        "ACP" => 9,
        "AMK" => 10,
        "ASA" => 11,
        "SOA" => 12,
        "ROV" => 13,
        "TVR" => 14,
        _ => return None,
    })
}

fn mission_log_to_catalog(log: &str) -> Option<&'static str> {
    Some(match log {
        "SANDORIA" => "sandoria",
        "BASTOK" => "bastok",
        "WINDURST" => "windurst",
        "ZILART" => "zilart",
        "TOAU" => "toau",
        "WOTG" => "wotg",
        "COP" => "cop",
        "ASSAULT" => "assault",
        "CAMPAIGN" => "campaign",
        "ACP" => "acp",
        "AMK" => "amk",
        "ASA" => "asa",
        "SOA" => "soa",
        "ROV" => "rov",
        "TVR" => "tvr",
        _ => return None,
    })
}

fn parse_mission_ids(text: &str) -> HashMap<(String, String), u32> {
    let mut catalog = String::new();
    let mut out = HashMap::new();
    for line in text.lines() {
        if let Some(log) = token_after(line, "xi.mission.area[xi.mission.log_id.") {
            if let Some(c) = mission_log_to_catalog(log) {
                catalog = c.to_string();
            }
        }
        if let Some(i) = line.find("xi.mission.id.") {
            let rest = &line[i + "xi.mission.id.".len()..];
            if let Some(end) = rest.find(']') {
                let c = rest[..end].trim_matches(['\'', '"', '[']).to_string();
                if c != "nation" && !c.is_empty() {
                    catalog = c;
                }
            }
        }
        let Some((name, num)) = parse_name_eq_num(line) else { continue };
        if catalog.is_empty() || name == "NONE" {
            continue;
        }
        if name.chars().all(|c| c.is_ascii_uppercase() || c == '_' || c.is_ascii_digit()) {
            out.insert((catalog.clone(), name), num);
        }
    }
    out
}

fn resolve_mission(hay: &str, ids: &HashMap<(String, String), u32>) -> Option<(u8, u32)> {
    let lsb_name = token_after(hay, "xi.mission.log_id.")?;
    let lsb = mission_lsb_log(lsb_name)?;
    let client_log = lsb_log_to_client(lsb)?;
    let catalog = token_after(hay, "xi.mission.id.")?;
    let const_name = token_after(hay, &format!("xi.mission.id.{catalog}."))?;
    let number = *ids.get(&(catalog.to_string(), const_name.to_string()))?;
    Some((client_log, number))
}

fn parse_mission_new(text: &str, ids: &HashMap<(String, String), u32>) -> Option<(u8, u32)> {
    let i = text.find("Mission:new(")?;
    resolve_mission(&text[i..], ids)
}

fn zone_at_pos_comment(line: &str) -> Option<u16> {
    let pos = line.find("!pos")?;
    let nums: Vec<u16> = line[pos..].split_whitespace().filter_map(|t| t.parse().ok()).collect();
    nums.last().copied()
}

fn collect_mission_header_npcs(text: &str, log: u8, number: u32, edges: &mut BTreeSet<MissionEdge>) {
    for line in text.lines().take(32) {
        let line = line.trim();
        if !line.starts_with("-- ") {
            continue;
        }
        let body = line.strip_prefix("-- ").unwrap_or(line).trim();
        let Some((name, rest)) = body.split_once(':') else { continue };
        if !rest.contains("!pos") {
            continue;
        }
        let npc = name.trim().replace("_", " ");
        if npc.starts_with('!') || npc.is_empty() || npc.starts_with('_') {
            continue;
        }
        let zone = zone_at_pos_comment(rest);
        push_mission_edge(edges, npc, log, number, "offer", zone);
    }
}

fn mission_section_role(text: &str, pos: usize) -> Option<&'static str> {
    let start = pos.saturating_sub(1600);
    let window = &text[start..pos];
    if window.contains("completeMission") || window.contains("mission:complete") {
        return Some("turnin");
    }
    if window.contains("mission.id.nation.NONE") || window.contains("not player:hasCompletedMission") {
        return Some("offer");
    }
    if window.contains("getCurrentMission") {
        return Some("progress");
    }
    None
}

fn collect_mission_if_npcs(
    text: &str,
    log: u8,
    number: u32,
    zone_ids: &HashMap<String, u16>,
    edges: &mut BTreeSet<MissionEdge>,
) {
    let mut byte = 0usize;
    let mut cur_zone = None;
    for line in text.lines() {
        if let Some(z) = zone_from_bracket(line, zone_ids) {
            cur_zone = Some(z);
        }
        if let Some(npc) = lua_npc_key_bytes(line) {
            if line.contains("mission:progress") {
                if let Some(role) = mission_section_role(text, byte) {
                    push_mission_edge(edges, npc.clone(), log, number, role, cur_zone);
                }
            }
        }
        byte += line.len() + 1;
    }
}

fn push_mission_edge(
    edges: &mut BTreeSet<MissionEdge>,
    npc: String,
    log: u8,
    number: u32,
    role: &'static str,
    zone: Option<u16>,
) {
    if ambiguous_npc(&npc) && zone.is_none() {
        return;
    }
    edges.insert(MissionEdge { npc, log, number, role, zone });
}

fn collect_mission_legacy_npc(
    path: &Path,
    text: &str,
    ids: &HashMap<(String, String), u32>,
    zone: Option<u16>,
    edges: &mut BTreeSet<MissionEdge>,
) {
    let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or("");
    let Some(npc) = npc_lua_name(stem) else { return };
    let mut offers = BTreeSet::new();
    let mut completes = BTreeSet::new();
    for line in text.lines() {
        if line.contains("addMission(") {
            if let Some((log, num)) = resolve_mission(line, ids) {
                offers.insert((log, num));
            }
        }
        if line.contains("completeMission(") {
            if let Some((log, num)) = resolve_mission(line, ids) {
                completes.insert((log, num));
            }
        }
    }
    for (log, number) in offers {
        push_mission_edge(edges, npc.clone(), log, number, "offer", zone);
    }
    for (log, number) in completes {
        push_mission_edge(edges, npc.clone(), log, number, "turnin", zone);
    }
}

fn walk_mission_npc_scripts(
    zones: &Path,
    ids: &HashMap<(String, String), u32>,
    zone_ids: &HashMap<String, u16>,
    edges: &mut BTreeSet<MissionEdge>,
) -> Result<()> {
    for zone in std::fs::read_dir(zones).with_context(|| zones.display().to_string())? {
        let zone = zone?;
        let key = zone.file_name().to_string_lossy().into_owned();
        let zid = zone_ids.get(&zone_key_from_folder(&key)).copied();
        let npcs = zone.path().join("npcs");
        if !npcs.is_dir() {
            continue;
        }
        for e in std::fs::read_dir(&npcs)? {
            let e = e?;
            let p = e.path();
            if p.extension().is_some_and(|x| x == "lua") {
                let text = std::fs::read_to_string(&p)?;
                collect_mission_legacy_npc(&p, &text, ids, zid, edges);
            }
        }
    }
    Ok(())
}

fn write_mission_lua(out: &Path, edges: &BTreeSet<MissionEdge>) -> Result<()> {
    if let Some(parent) = out.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let mut by_npc: BTreeMap<String, Vec<MissionEdge>> = BTreeMap::new();
    for e in edges {
        by_npc.entry(e.npc.clone()).or_default().push(e.clone());
    }
    let mut w = String::from(
        "-- Generated by `vana-client questmark-gen` from LandSandBoat. Do not edit.\n\
         -- Regenerate after LSB work; load with require(\"npc_mission.generated\").\n\n\
         return {\n",
    );
    for (npc, mut list) in by_npc {
        list.sort_by(|a, b| (a.log, a.number, a.role).cmp(&(b.log, b.number, b.role)));
        let esc = npc.replace('\\', "\\\\").replace('"', "\\\"");
        w.push_str(&format!("  [\"{esc}\"] = {{\n"));
        for e in list {
            if let Some(z) = e.zone {
                w.push_str(&format!(
                    "    {{ log = {}, number = {}, role = {:?}, zone = {z} }},\n",
                    e.log, e.number, e.role
                ));
            } else {
                w.push_str(&format!("    {{ log = {}, number = {}, role = {:?} }},\n", e.log, e.number, e.role));
            }
        }
        w.push_str("  },\n");
    }
    w.push_str("}\n");
    std::fs::write(out, w).with_context(|| format!("writing {}", out.display()))?;
    Ok(())
}

fn quest_log_area(log: &str) -> Option<u8> {
    Some(match log {
        "SANDORIA" => 0,
        "BASTOK" => 1,
        "WINDURST" => 2,
        "JEUNO" => 3,
        "OTHER_AREAS" => 4,
        "OUTLANDS" => 5,
        "AHT_URHGAN" => 6,
        "CRYSTAL_WAR" => 7,
        "ABYSSEA" => 8,
        "ADOULIN" => 9,
        "COALITION" => 10,
        _ => return None,
    })
}

fn catalog_to_log(catalog: &str) -> String {
    match catalog {
        "sandoria" => "SANDORIA".into(),
        "bastok" => "BASTOK".into(),
        "windurst" => "WINDURST".into(),
        "jeuno" => "JEUNO".into(),
        "otherAreas" => "OTHER_AREAS".into(),
        "outlands" => "OUTLANDS".into(),
        "ahtUrhgan" => "AHT_URHGAN".into(),
        "crystalWar" => "CRYSTAL_WAR".into(),
        "abyssea" => "ABYSSEA".into(),
        "adoulin" => "ADOULIN".into(),
        "coalition" => "COALITION".into(),
        other => other.to_ascii_uppercase(),
    }
}

fn ambiguous_npc(name: &str) -> bool {
    matches!(
        name,
        "Moogle"
            | "Monument"
            | "Nomad Moogle"
            | "???"
            | "Home Point"
            | "Waypoint"
            | "Cavernous Maw"
            | "Cavernous Maw 2"
            | "Treasure Chest"
            | "Treasure Coffer"
            | "Treasure Casket"
    )
}

fn load_zone_ids(lsb: &Path) -> Result<HashMap<String, u16>> {
    let path = lsb.join("data/enums/zone.yaml");
    let text = std::fs::read_to_string(&path).with_context(|| path.display().to_string())?;
    let mut out = HashMap::new();
    let mut in_values = false;
    for line in text.lines() {
        if line.starts_with("values:") {
            in_values = true;
            continue;
        }
        if !in_values {
            continue;
        }
        if line.starts_with(' ') || line.starts_with('\t') {
            let Some((k, v)) = line.trim().split_once(':') else { continue };
            if let Ok(id) = v.trim().parse::<u16>() {
                out.insert(k.trim().to_string(), id);
            }
        } else if !line.trim().is_empty() {
            break;
        }
    }
    anyhow::ensure!(!out.is_empty(), "no zones in {}", path.display());
    Ok(out)
}

fn zone_key_from_folder(name: &str) -> String {
    name.to_ascii_uppercase()
}

fn zone_from_bracket(line: &str, zone_ids: &HashMap<String, u16>) -> Option<u16> {
    let line = line.trim();
    let rest = line.strip_prefix("[xi.zone.")?;
    let key = rest.split(']').next()?.trim();
    zone_ids.get(key).copied()
}

fn looks_like_npc_name(name: &str) -> bool {
    let name = name.trim();
    if name.is_empty() || name.len() > 48 {
        return false;
    }
    name.contains('_') || name.contains('-') || name.starts_with(|c: char| c.is_ascii_uppercase())
}

fn npc_lua_name(stem: &str) -> Option<String> {
    let name = stem.replace('_', " ");
    looks_like_npc_name(&name).then(|| name.trim().to_string())
}

fn lua_npc_key_bytes(line: &str) -> Option<String> {
    let trimmed = line.trim_start();
    let (rest, quote) =
        trimmed.strip_prefix("['").map(|r| (r, '\'')).or_else(|| trimmed.strip_prefix("[\"").map(|r| (r, '"')))?;
    let end = rest.find(quote)?;
    let key = rest[..end].trim();
    if key.is_empty() || key.len() > 48 || key.chars().any(|c| c.is_ascii_control()) {
        return None;
    }
    // Real NPC keys look like Gulldago, Illu_Bohjaa, Naiko-Paneiko — not zone four-cc tokens.
    if !looks_like_npc_name(key) {
        return None;
    }
    Some(key.replace('_', " "))
}

fn parse_quest_ids(text: &str) -> HashMap<(String, String), u32> {
    let mut out = HashMap::new();
    let mut log = None;
    for line in text.lines() {
        if let Some(i) = line.find("xi.questLog.") {
            let rest = &line[i + "xi.questLog.".len()..];
            if let Some(end) = rest.find(']') {
                log = Some(rest[..end].to_string());
            }
        }
        let Some(ref cur) = log else { continue };
        let Some((name, num)) = parse_name_eq_num(line.trim()) else { continue };
        if !name.chars().all(|c| c.is_ascii_uppercase() || c == '_' || c.is_ascii_digit()) {
            continue;
        }
        out.insert((cur.clone(), name), num);
    }
    out
}

fn parse_name_eq_num(line: &str) -> Option<(String, u32)> {
    let line = line.trim().trim_start_matches('{').trim();
    let (name, rest) = line.split_once('=')?;
    let name = name.trim().trim_end_matches(',');
    if name.is_empty() || name.starts_with('[') || name.starts_with("--") {
        return None;
    }
    let num: u32 = rest.split(['-', '/']).next()?.trim().trim_end_matches(',').parse().ok()?;
    Some((name.to_string(), num))
}

fn token_after<'a>(hay: &'a str, prefix: &str) -> Option<&'a str> {
    let i = hay.find(prefix)?;
    let rest = &hay[i + prefix.len()..];
    let end = rest.find(|c: char| !c.is_ascii_alphanumeric() && c != '_')?;
    Some(&rest[..end])
}

fn parse_quest_ref(hay: &str) -> Option<(String, String)> {
    let catalog = token_after(hay, "xi.quest.id.")?;
    let const_name = token_after(hay, &format!("xi.quest.id.{catalog}."))?;
    Some((catalog_to_log(catalog), const_name.to_string()))
}

fn resolve_quest(hay: &str, ids: &HashMap<(String, String), u32>) -> Option<(u8, u32)> {
    let area = quest_log_area(token_after(hay, "xi.questLog.")?)?;
    let (log2, qname) = parse_quest_ref(hay)?;
    Some((area, *ids.get(&(log2, qname))?))
}

fn parse_quest_new(text: &str, ids: &HashMap<(String, String), u32>) -> Option<(u8, u32)> {
    let i = text.find("Quest:new(")?;
    resolve_quest(&text[i..], ids)
}

fn section_status_before(text: &str, pos: usize) -> Option<&'static str> {
    let start = pos.saturating_sub(1200);
    let window = &text[start..pos];
    if window.contains("QUEST_COMPLETED") {
        return None;
    }
    if window.contains("QUEST_ACCEPTED") || window.contains("status == xi.questStatus.QUEST_ACCEPTED") {
        return Some("progress");
    }
    if window.contains("QUEST_AVAILABLE") || window.contains("status == xi.questStatus.QUEST_AVAILABLE") {
        return Some("offer");
    }
    None
}

fn npc_block_has_trade(text: &str, start: usize) -> bool {
    text[start..].lines().take(48).any(|l| l.contains("onTrade"))
}

fn push_edge(edges: &mut BTreeSet<Edge>, npc: String, area: u8, number: u32, role: &'static str, zone: Option<u16>) {
    if ambiguous_npc(&npc) && zone.is_none() {
        return;
    }
    edges.insert(Edge { npc, area, number, role, zone });
}

fn collect_if_npcs(text: &str, area: u8, number: u32, zone_ids: &HashMap<String, u16>, edges: &mut BTreeSet<Edge>) {
    let mut byte = 0usize;
    let mut cur_zone = None;
    for line in text.lines() {
        if let Some(z) = zone_from_bracket(line, zone_ids) {
            cur_zone = Some(z);
        }
        if let Some(npc) = lua_npc_key_bytes(line) {
            if let Some(role) = section_status_before(text, byte) {
                push_edge(edges, npc.clone(), area, number, role, cur_zone);
                if role == "progress" && npc_block_has_trade(text, byte) {
                    push_edge(edges, npc, area, number, "turnin", cur_zone);
                }
            }
        }
        byte += line.len() + 1;
    }
}

fn collect_legacy_npc(
    path: &Path,
    text: &str,
    ids: &HashMap<(String, String), u32>,
    zone: Option<u16>,
    edges: &mut BTreeSet<Edge>,
) {
    let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or("");
    let Some(npc) = npc_lua_name(stem) else { return };
    let mut offers = BTreeSet::new();
    let mut completes = BTreeSet::new();
    for line in text.lines() {
        if line.contains("addQuest(") {
            if let Some((area, num)) = resolve_quest(line, ids) {
                offers.insert((area, num));
            }
        }
        if line.contains("completeQuest(") {
            if let Some((area, num)) = resolve_quest(line, ids) {
                completes.insert((area, num));
            }
        }
    }
    for (area, number) in offers {
        push_edge(edges, npc.clone(), area, number, "offer", zone);
    }
    for (area, number) in completes {
        push_edge(edges, npc.clone(), area, number, "turnin", zone);
    }
}

fn walk_lua(dir: &Path, f: &mut dyn FnMut(&Path, &str)) -> Result<()> {
    for e in std::fs::read_dir(dir).with_context(|| dir.display().to_string())? {
        let e = e?;
        let p = e.path();
        if p.is_dir() {
            walk_lua(&p, f)?;
        } else if p.extension().is_some_and(|x| x == "lua") {
            let text = std::fs::read_to_string(&p)?;
            f(&p, &text);
        }
    }
    Ok(())
}

fn walk_npc_scripts(
    zones: &Path,
    ids: &HashMap<(String, String), u32>,
    zone_ids: &HashMap<String, u16>,
    edges: &mut BTreeSet<Edge>,
) -> Result<()> {
    for zone in std::fs::read_dir(zones).with_context(|| zones.display().to_string())? {
        let zone = zone?;
        let key = zone.file_name().to_string_lossy().into_owned();
        let zid = zone_ids.get(&zone_key_from_folder(&key)).copied();
        let npcs = zone.path().join("npcs");
        if !npcs.is_dir() {
            continue;
        }
        for e in std::fs::read_dir(&npcs)? {
            let e = e?;
            let p = e.path();
            if p.extension().is_some_and(|x| x == "lua") {
                let text = std::fs::read_to_string(&p)?;
                collect_legacy_npc(&p, &text, ids, zid, edges);
            }
        }
    }
    Ok(())
}

fn write_lua(out: &Path, edges: &BTreeSet<Edge>) -> Result<()> {
    if let Some(parent) = out.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let mut by_npc: BTreeMap<String, Vec<Edge>> = BTreeMap::new();
    for e in edges {
        by_npc.entry(e.npc.clone()).or_default().push(e.clone());
    }
    let mut w = String::from(
        "-- Generated by `vana-client questmark-gen` from LandSandBoat. Do not edit.\n\
         -- Regenerate after LSB quest work; load with require(\"npc_quest.generated\").\n\n\
         return {\n",
    );
    for (npc, mut list) in by_npc {
        list.sort_by(|a, b| (a.area, a.number, a.role).cmp(&(b.area, b.number, b.role)));
        let esc = npc.replace('\\', "\\\\").replace('"', "\\\"");
        w.push_str(&format!("  [\"{esc}\"] = {{\n"));
        for e in list {
            if let Some(z) = e.zone {
                w.push_str(&format!(
                    "    {{ area = {}, number = {}, role = {:?}, zone = {z} }},\n",
                    e.area, e.number, e.role
                ));
            } else {
                w.push_str(&format!("    {{ area = {}, number = {}, role = {:?} }},\n", e.area, e.number, e.role));
            }
        }
        w.push_str("  },\n");
    }
    w.push_str("}\n");
    std::fs::write(out, w).with_context(|| format!("writing {}", out.display()))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windurst_m1_1_lsb_log_maps_to_client() {
        let client = lsb_log_to_client(mission_lsb_log("WINDURST").unwrap()).unwrap();
        assert_eq!(client, 2);
        let cop = lsb_log_to_client(mission_lsb_log("COP").unwrap()).unwrap();
        assert_eq!(cop, 4);
    }

    #[test]
    fn illu_legacy() {
        let mut ids = HashMap::new();
        ids.insert((String::from("WINDURST"), String::from("CREEPY_CRAWLIES")), 39);
        let text = "player:addQuest(xi.questLog.WINDURST, xi.quest.id.windurst.CREEPY_CRAWLIES)\n\
                    player:completeQuest(xi.questLog.WINDURST, xi.quest.id.windurst.CREEPY_CRAWLIES)";
        let mut edges = BTreeSet::new();
        collect_legacy_npc(Path::new("Illu_Bohjaa.lua"), text, &ids, Some(230), &mut edges);
        assert!(edges.contains(&Edge {
            npc: "Illu Bohjaa".into(),
            area: 2,
            number: 39,
            role: "offer",
            zone: Some(230),
        }));
        assert!(edges.contains(&Edge {
            npc: "Illu Bohjaa".into(),
            area: 2,
            number: 39,
            role: "turnin",
            zone: Some(230),
        }));
    }
}

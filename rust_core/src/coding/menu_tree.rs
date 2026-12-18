use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct MenuLeafConfig {
    pub object_code: String,
    pub needs_param: bool,
    pub param_hint: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct MenuNode {
    pub key: String,
    pub label: String,
    pub code_digit: String,
    pub children: Vec<MenuNode>,
    pub leaf_config: Option<MenuLeafConfig>,
}

fn geometry_nodes(prefix: &str, obj_code: &str, needs_param: bool, param_hint: &str) -> Vec<MenuNode> {
    let geoms = [
        ("1", "Arc / Courbe"),
        ("2", "Ligne droite"),
        ("3", "Objet 2 pts"),
        ("4", "Objet 3 pts"),
    ];
    geoms
        .into_iter()
        .map(|(digit, label)| MenuNode {
            key: format!("{prefix}_{digit}"),
            label: label.to_string(),
            code_digit: digit.to_string(),
            children: Vec::new(),
            leaf_config: Some(MenuLeafConfig {
                object_code: obj_code.to_string(),
                needs_param,
                param_hint: param_hint.to_string(),
            }),
        })
        .collect()
}

fn action_nodes(prefix: &str, obj_code: &str, needs_param: bool, param_hint: &str) -> Vec<MenuNode> {
    let actions = [
        ("0", "Ouverture"),
        ("1", "Intermédiaire"),
        ("2", "Fermeture"),
        ("3", "Clôture"),
        ("4", "Point isolé / Symbole"),
    ];
    actions
        .into_iter()
        .map(|(digit, label)| {
            let child_prefix = format!("{prefix}_{digit}");
            MenuNode {
                key: child_prefix.clone(),
                label: label.to_string(),
                code_digit: digit.to_string(),
                children: geometry_nodes(&child_prefix, obj_code, needs_param, param_hint),
                leaf_config: None,
            }
        })
        .collect()
}

fn object_node(
    key_prefix: &str,
    digit: &str,
    obj_code: &str,
    label: &str,
    needs_param: bool,
    param_hint: &str,
) -> MenuNode {
    let node_key = format!("{key_prefix}_{digit}");
    MenuNode {
        key: node_key.clone(),
        label: label.to_string(),
        code_digit: digit.to_string(),
        children: action_nodes(&node_key, obj_code, needs_param, param_hint),
        leaf_config: Some(MenuLeafConfig {
            object_code: obj_code.to_string(),
            needs_param,
            param_hint: param_hint.to_string(),
        }),
    }
}

pub fn default_menu_tree() -> Vec<MenuNode> {
    vec![
        MenuNode {
            key: "cat_1".to_string(),
            label: "Voirie & Sols".to_string(),
            code_digit: "1".to_string(),
            leaf_config: None,
            children: vec![
                object_node("cat_1", "1", "11", "Bordure Gauche", false, ""),
                object_node("cat_1", "2", "12", "Bordure Droite", false, ""),
                object_node("cat_1", "3", "13", "Caniveau", false, ""),
                object_node("cat_1", "4", "14", "Fil d'eau", false, ""),
                object_node("cat_1", "5", "15", "Bitume / Enrobé", false, ""),
                object_node("cat_1", "6", "16", "Trottoir", false, ""),
                object_node("cat_1", "7", "17", "Axe chaussée", false, ""),
            ],
        },
        MenuNode {
            key: "cat_2".to_string(),
            label: "Bâti & Clôtures".to_string(),
            code_digit: "2".to_string(),
            leaf_config: None,
            children: vec![
                object_node("cat_2", "1", "21", "Mur", false, ""),
                object_node("cat_2", "2", "22", "Façade", false, ""),
                object_node("cat_2", "3", "23", "Ouverture / Porte", false, ""),
                object_node("cat_2", "4", "24", "Clôture", false, ""),
                object_node("cat_2", "5", "25", "Pilier / Poteau", false, ""),
                object_node("cat_2", "6", "26", "Escalier", false, ""),
            ],
        },
        MenuNode {
            key: "cat_3".to_string(),
            label: "Végétation".to_string(),
            code_digit: "3".to_string(),
            leaf_config: None,
            children: vec![
                object_node("cat_3", "1", "31", "Herbe / Pelouse", false, ""),
                object_node("cat_3", "2", "32", "Jardin / Massif", false, ""),
                object_node("cat_3", "3", "33", "Haie", false, ""),
                object_node("cat_3", "4", "34", "Arbre", true, "Diamètre (m)"),
                object_node("cat_3", "5", "35", "Talus haut", false, ""),
                object_node("cat_3", "6", "36", "Talus bas", false, ""),
            ],
        },
        MenuNode {
            key: "cat_4".to_string(),
            label: "Réseaux & Mobilier".to_string(),
            code_digit: "4".to_string(),
            leaf_config: None,
            children: vec![
                object_node("cat_4", "1", "41", "Plaque 2 pts", true, "Largeur (m)"),
                object_node("cat_4", "2", "42", "Plaque 3 pts", false, ""),
                object_node("cat_4", "3", "43", "Regard circ.", false, ""),
                object_node("cat_4", "4", "44", "Coffret 2/3 pts", true, "Largeur (m)"),
                object_node("cat_4", "5", "45", "Candélabre", false, ""),
                object_node("cat_4", "6", "46", "Bouche à clé", false, ""),
            ],
        },
        MenuNode {
            key: "cat_5".to_string(),
            label: "Géométrie libre".to_string(),
            code_digit: "5".to_string(),
            leaf_config: None,
            children: vec![
                object_node("cat_5", "1", "01", "Ligne libre", false, ""),
                object_node("cat_5", "2", "02", "Arc libre", false, ""),
                object_node("cat_5", "3", "53", "Référence / Cible", false, ""),
            ],
        },
    ]
}

pub fn default_menu_tree_json() -> String {
    serde_json::to_string_pretty(&default_menu_tree()).unwrap_or_else(|_| "[]".to_string())
}

pub fn resolve_fast_code(tree: &[MenuNode], digits: &str) -> Option<(String, String)> {
    let clean = digits.trim();
    if clean.len() != 4 || !clean.chars().all(|c| c.is_ascii_digit()) {
        return None;
    }
    let d1 = &clean[0..1];
    let d2 = &clean[1..2];
    let d3 = &clean[2..3];
    let d4 = &clean[3..4];

    // Map 01/02 fast codes to category 5 (Géométrie libre) if needed
    let cat_digit = if d1 == "0" { "5" } else { d1 };
    let cat = tree.iter().find(|n| n.code_digit == cat_digit)?;
    let obj = cat
        .children
        .iter()
        .find(|n| {
            n.code_digit == d2
                || n.leaf_config
                    .as_ref()
                    .map(|l| l.object_code == &clean[0..2])
                    .unwrap_or(false)
        })?;
    let act = obj.children.iter().find(|n| n.code_digit == d3)?;
    let geom = act.children.iter().find(|n| n.code_digit == d4)?;

    let obj_code = obj
        .leaf_config
        .as_ref()
        .map(|l| l.object_code.as_str())
        .unwrap_or(&clean[0..2]);
    let final_code = format!("{obj_code}{d3}{d4}");
    let breadcrumb = format!("{} > {} > {} > {}", cat.label, obj.label, act.label, geom.label);
    Some((final_code, breadcrumb))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_default_menu_tree_json_roundtrip() {
        let json = default_menu_tree_json();
        let parsed: Vec<MenuNode> = serde_json::from_str(&json).expect("valid menu tree JSON");
        assert_eq!(parsed.len(), 5);
        assert_eq!(parsed[1].label, "Bâti & Clôtures");
        assert_eq!(parsed[1].children[0].children.len(), 5);
        assert_eq!(parsed[1].children[0].children[1].children.len(), 4);
    }

    #[test]
    fn test_resolve_fast_code_2112_and_0102() {
        let tree = default_menu_tree();
        let (code, path) = resolve_fast_code(&tree, "2112").expect("2112 resolved");
        assert_eq!(code, "2112");
        assert_eq!(path, "Bâti & Clôtures > Mur > Intermédiaire > Ligne droite");

        let (free_code, free_path) = resolve_fast_code(&tree, "0102").expect("0102 resolved");
        assert_eq!(free_code, "0102");
        assert_eq!(free_path, "Géométrie libre > Ligne libre > Ouverture > Ligne droite");

        let (ref_code, ref_path) = resolve_fast_code(&tree, "5342").expect("5342 resolved");
        assert_eq!(ref_code, "5342");
        assert_eq!(
            ref_path,
            "Géométrie libre > Référence / Cible > Point isolé / Symbole > Ligne droite"
        );
    }
}

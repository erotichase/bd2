#!/usr/bin/env python3
"""Extract official BD2 UI icons & character portraits from local Unity Addressables cache."""

import argparse
import json
import os
import re
import sys
import tempfile
import warnings
from pathlib import Path

warnings.filterwarnings("ignore")

from PIL import Image
import UnityPy


STANDALONE_BUNDLES = [
    "common-illustinventory_1_assets_all",
    "common-costumeicon_l_1_assets_all",
    "common-charicon_1_assets_all",
    "common-equipmenticon_l_1_assets_all",
    "common-resourceicon_l_1_assets_all",
    "common-elementicon_1_assets_all",
    "common-packunopened_1_assets_all",
    "common-foodicon_l_1_assets_all",
    "common-useitemicon_l_1_assets_all",
    "common-questitemicon_l_1_assets_all",
    "common-collectionicon_l_1_assets_all",
]

ATLAS_PAIRS = [
    (
        "common-currencyicon_1_assets_all",
        "common-ui-atlas_assets_ui/atlas/currencygui.spriteatlasv2",
    ),
]


def detect_unity_version(game_app: Path | None) -> str:
    candidates = []
    if game_app is not None:
        candidates.append(game_app / "Contents/Resources/Data/globalgamemanagers")
    candidates.extend([
        Path("/Applications/BD2Game.app/Contents/Resources/Data/globalgamemanagers"),
        Path.home() / "Applications/BD2Game.app/Contents/Resources/Data/globalgamemanagers",
    ])
    for path in candidates:
        if path.is_file():
            try:
                head = path.read_bytes()[:256]
                m = re.search(rb"20\d\d\.\d+\.\d+[a-z]\d+", head)
                if m:
                    return m.group(0).decode("ascii", errors="ignore")
            except OSError:
                pass
    return "2022.3.62f2"


def save_image(img: Image.Image, dest: Path, max_dim: int = 256) -> bool:
    if dest.exists():
        return False
    w, h = img.size
    if w <= 0 or h <= 0:
        return False
    if max(w, h) > max_dim:
        scale = max_dim / float(max(w, h))
        new_size = (max(1, int(round(w * scale))), max(1, int(round(h * scale))))
        img = img.resize(new_size, Image.LANCZOS)
    if img.mode not in ("RGBA", "RGB"):
        img = img.convert("RGBA")
    tmp_fd, tmp_name = tempfile.mkstemp(prefix=".img.", suffix=".png", dir=dest.parent)
    os.close(tmp_fd)
    try:
        img.save(tmp_name, format="PNG", optimize=False)
        os.chmod(tmp_name, 0o600)
        os.replace(tmp_name, dest)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        return False
    return True


def sanitize_name(name: str) -> str:
    return re.sub(r"[^A-Za-z0-9_.-]+", "_", name.strip())


def extract_assets(
    output_root: Path,
    addressables_dir: Path,
    unity_cache_dir: Path,
    game_app: Path | None,
) -> dict:
    file_json_path = addressables_dir / "file.json"
    if not file_json_path.is_file():
        raise FileNotFoundError(f"Missing Addressables manifest: {file_json_path}")

    manifest = json.loads(file_json_path.read_text(encoding="utf-8"))
    version = str(manifest.get("version") or "local")
    by_name = {
        entry.get("readableName"): entry
        for entry in manifest.get("bundles", [])
        if entry.get("readableName")
    }

    UnityPy.config.FALLBACK_UNITY_VERSION = detect_unity_version(game_app)

    output_root.mkdir(parents=True, exist_ok=True)
    os.chmod(output_root, 0o700)
    version_dir = output_root / version
    version_dir.mkdir(parents=True, exist_ok=True)
    os.chmod(version_dir, 0o700)

    complete_marker = version_dir / ".complete"
    if complete_marker.is_file():
        try:
            cached = json.loads(complete_marker.read_text(encoding="utf-8"))
            if cached.get("version") == version and int(cached.get("total", 0)) > 0:
                return {"version": version, "directory": str(version_dir), "exported": 0, "total": cached["total"], "cached": True}
        except Exception:
            pass

    exported = 0
    existing = 0

    def bundle_data_path(readable_name: str) -> Path | None:
        info = by_name.get(readable_name)
        if not info:
            return None
        p = unity_cache_dir / info["bundleName"] / info["hash"] / "__data"
        return p if p.is_file() else None

    # 1. Standalone Texture2D bundles (plus Sprites fallback if no Texture2D exists)
    for bname in STANDALONE_BUNDLES:
        data_path = bundle_data_path(bname)
        if not data_path:
            continue
        env = UnityPy.load(str(data_path))
        saw_tex = False
        for obj in env.objects:
            if obj.type.name == "Texture2D":
                saw_tex = True
                try:
                    tex = obj.read()
                    safe = sanitize_name(tex.m_Name)
                    if not safe or safe.startswith("sactx-"):
                        continue
                    dest = version_dir / f"{safe}.png"
                    if dest.exists():
                        existing += 1
                        continue
                    if save_image(tex.image, dest):
                        exported += 1
                except Exception:
                    pass
        if not saw_tex:
            for obj in env.objects:
                if obj.type.name == "Sprite":
                    try:
                        spr = obj.read()
                        safe = sanitize_name(spr.m_Name)
                        if not safe:
                            continue
                        dest = version_dir / f"{safe}.png"
                        if dest.exists():
                            existing += 1
                            continue
                        if save_image(spr.image, dest):
                            exported += 1
                    except Exception:
                        pass

    # 2. SpriteAtlas pairs
    for spr_bundle, atlas_bundle in ATLAS_PAIRS:
        p1 = bundle_data_path(spr_bundle)
        p2 = bundle_data_path(atlas_bundle)
        if not p1 or not p2:
            continue
        env = UnityPy.load(str(p1), str(p2))
        for obj in env.objects:
            if obj.type.name == "Sprite":
                try:
                    spr = obj.read()
                    safe = sanitize_name(spr.m_Name)
                    if not safe:
                        continue
                    dest = version_dir / f"{safe}.png"
                    if dest.exists():
                        existing += 1
                        continue
                    if save_image(spr.image, dest):
                        exported += 1
                except Exception:
                    pass

    total_files = sum(1 for p in version_dir.iterdir() if p.suffix == ".png")
    payload = {"version": version, "total": total_files, "newly_exported": exported}
    complete_marker.write_text(json.dumps(payload), encoding="utf-8")
    os.chmod(complete_marker, 0o600)
    return {"version": version, "directory": str(version_dir), "exported": exported, "total": total_files, "cached": False}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Extract BD2 UI icons & portraits to PNG cache.")
    parser.add_argument(
        "--output",
        type=Path,
        default=Path.home() / "Library/Application Support/BD2Starter/AssetCache",
    )
    parser.add_argument(
        "--addressables",
        type=Path,
        default=Path.home() / "Library/Application Support/local.bd2.game/com.unity.addressables",
    )
    parser.add_argument(
        "--unity-cache",
        type=Path,
        default=Path.home() / "Library/Caches/local.bd2.game",
    )
    parser.add_argument("--game-app", type=Path, default=None)
    args = parser.parse_args(argv)
    try:
        result = extract_assets(
            output_root=args.output,
            addressables_dir=args.addressables,
            unity_cache_dir=args.unity_cache,
            game_app=args.game_app,
        )
        print(json.dumps(result, ensure_ascii=False))
        return 0
    except Exception as exc:
        print(f"extract-assets error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

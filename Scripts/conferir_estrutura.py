#!/usr/bin/env python3
"""Checagens estáticas portáteis. Não substituem swift test ou xcodebuild."""
import json
import pathlib
import plistlib
import re
import struct
import sys
import xml.etree.ElementTree as ET
from collections import Counter

ROOT = pathlib.Path(__file__).resolve().parent.parent
PROJECT = ROOT / "JARVIS.xcodeproj"
issues = []


def check(test, detail):
    if not test:
        issues.append(detail)


def plist(name):
    with (ROOT / "App" / "Resources" / name).open("rb") as file:
        return plistlib.load(file)


def verify():
    pbx = (PROJECT / "project.pbxproj").read_text(encoding="utf-8")
    scheme = ET.parse(PROJECT / "xcshareddata" / "xcschemes" / "JARVIS.xcscheme")
    objects = re.findall(r"^\t\t([0-9A-F]{24}) /\* .*? \*/ = \{", pbx, re.M)
    all_ids = set(re.findall(r"\b[0-9A-F]{24}\b", pbx))
    check(len(objects) == len(set(objects)), "Identificadores repetidos no projeto.")
    check(set(objects) == all_ids, "Referência a objeto ausente no projeto.")
    for ref in scheme.findall(".//BuildableReference"):
        check(ref.attrib["BlueprintIdentifier"] in all_ids, "Alvo ausente no esquema compartilhado.")
    test_names = {ref.attrib["BlueprintName"] for ref in scheme.findall(".//TestableReference/BuildableReference")}
    check(test_names == {"JARVISTests", "JARVISUITests"}, "O esquema precisa dos dois alvos de teste.")
    check(pbx.count("isa = PBXNativeTarget;") == 3, "Revise os alvos do Xcode.")
    check('IPHONEOS_DEPLOYMENT_TARGET = "17.0";' in pbx, "Confira a plataforma mínima.")
    swift = list((ROOT / "App").rglob("*.swift")) + list((ROOT / "Tests").rglob("*.swift"))
    names = Counter(item.name for item in swift)
    sources = Counter(re.findall(r"/\* ([^*\n/]+\.swift) in Sources \*/ =", pbx))
    check(names == sources, "Arquivos Swift divergem da lista de compilação do Xcode.")
    check(max(names.values()) == 1, "Dois arquivos Swift têm o mesmo nome.")
    entrypoints = 0
    for path in swift:
        content = path.read_text(encoding="utf-8")
        entrypoints += len(re.findall(r"@main\b", content))
        check(not re.search(r"\bAIza[\w-]{24,}|BEGIN [A-Z ]*PRIVATE KEY", content), "Possível segredo em " + path.name)
        if "App" in path.relative_to(ROOT).parts:
            check(not re.search(r"\b(print|debugPrint|NSLog|dump)\s*\(", content), "Revise saída de depuração em " + path.name)
    check(entrypoints == 1, "É preciso exatamente um ponto de entrada.")
    info = plist("Info.plist")
    for permission in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSCameraUsageDescription",
                       "NSCalendarsFullAccessUsageDescription", "NSRemindersFullAccessUsageDescription"):
        check(len(info.get(permission, "")) > 20, "Finalidade ausente para " + permission)
    check(not info.get("UIBackgroundModes"), "Este projeto não usa captura contínua em segundo plano.")
    check("NSAppTransportSecurity" not in info, "Revise as políticas de transporte.")
    privacy = plist("PrivacyInfo.xcprivacy")
    check(privacy.get("NSPrivacyTracking") is False, "Revise o manifesto de privacidade.")
    check("PrivacyInfo.xcprivacy in Resources" in pbx and "Assets.xcassets in Resources" in pbx,
          "Faltam os recursos do aplicativo.")
    assets = ROOT / "App" / "Resources" / "Assets.xcassets"
    for contents in assets.rglob("Contents.json"):
        json.loads(contents.read_text(encoding="utf-8"))
    icon_dir = assets / "AppIcon.appiconset"
    meta = json.loads((icon_dir / "Contents.json").read_text(encoding="utf-8"))
    image = (icon_dir / meta["images"][0]["filename"]).read_bytes()
    check(image[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", image[16:24]) == (1024, 1024)
          and image[25] == 2, "Ícone inválido. Esperado PNG RGB 1024 × 1024.")
    forbidden = {".key", ".p8", ".p12", ".pem", ".cer", ".mobileprovision", ".ipa"}
    for folder in ("App", "Tests", "JARVIS.xcodeproj"):
        for path in (ROOT / folder).rglob("*"):
            check(path.suffix.lower() not in forbidden and not path.name.startswith(".env"), "Artefato inesperado: " + path.name)
    if issues:
        print("\n".join(issues), file=sys.stderr)
        sys.exit(1)
    print(f"Estrutura verificada. {len(swift)} arquivos Swift, 3 alvos, 1 esquema compartilhado, permissões e ícone válidos.")


if __name__ == "__main__":
    verify()

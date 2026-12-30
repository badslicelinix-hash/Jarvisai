#!/usr/bin/env python3
"""Valida um IPA iOS moderno com executável arm64 nativo. Independente do sistema de compilação."""
import plistlib
import struct
import sys
import zipfile
from pathlib import PurePosixPath


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def verify(path):
    with zipfile.ZipFile(path) as package:
        names = package.namelist()
        require(len(names) == len(set(names)), "Caminho duplicado")
        require(all(name.startswith("Payload/") and ".." not in PurePosixPath(name).parts for name in names),
                "Caminho externo ao Payload")
        require(package.testzip() is None, "Erro de integridade")
        base = "Payload/JARVIS.app/"
        info = plistlib.loads(package.read(base + "Info.plist"))
        require(info["CFBundleExecutable"] == "JARVIS", "Executável incorreto")
        require("iPhoneOS" in info["CFBundleSupportedPlatforms"], "Destino incompatível")
        require(info["CFBundleIdentifier"] == "local.jarvis.assistente", "Identificador inesperado")
        require(not any(x.endswith((".p12", ".mobileprovision", ".cer", ".p8", ".key", ".swift")) for x in names),
                "Conteúdo de desenvolvimento ou de assinatura indevido")
        executable = package.read(base + "JARVIS")
        magic, cpu, _, kind, ncmds, size, _, _ = struct.unpack_from("<8I", executable)
        require((magic, cpu, kind) == (0xFEEDFACF, 0x0100000C, 2), "Esperado binário Mach-O arm64")
        pos = 32
        found_ios = False
        require(pos + size <= len(executable), "Cabeçalho truncado")
        for _ in range(ncmds):
            cmd, length = struct.unpack_from("<II", executable, pos)
            require(length >= 8 and pos + length <= 32 + size, "Comando Mach-O inválido")
            if cmd == 0x32:
                platform = struct.unpack_from("<I", executable, pos + 8)[0]
                require(platform == 2, "O executável não foi criado para um iPhone físico")
                found_ios = True
            pos += length
        require(found_ios and pos == 32 + size, "Plataforma iOS não verificada")
        print("IPA conferido, aplicativo nativo arm64 para iPhoneOS.")


if __name__ == "__main__":
    verify(sys.argv[1])

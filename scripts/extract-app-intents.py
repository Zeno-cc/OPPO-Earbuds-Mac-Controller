#!/usr/bin/env python3
"""Generate App Intents metadata from the exact SwiftPM BudsBar module inputs."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile


def frontend_arguments(arguments):
    """Retain compile semantics, removing only driver scheduling/output controls."""
    result = []
    index = 0
    while index < len(arguments):
        item = arguments[index]
        if item in {"-incremental", "-enable-batch-mode", "-serialize-diagnostics",
                    "-parseable-output", "-whole-module-optimization"} or (
                item.startswith("-j") and item[2:].isdigit()):
            index += 1
            continue
        if item == "-index-store-path":
            index += 2
            continue
        if item == "-Xfrontend":
            index += 1
            continue
        result.append(item)
        index += 1
    return result


def generate(bin_directory, resources_directory):
    sdk = Path(subprocess.check_output(["/usr/bin/xcrun", "--show-sdk-path"], text=True).strip())
    processor = Path(subprocess.check_output(
        ["/usr/bin/xcrun", "--find", "appintentsmetadataprocessor"], text=True).strip())
    toolchain = processor.parent.parent.parent
    xcode_version = subprocess.check_output(["/usr/bin/xcodebuild", "-version"], text=True)
    build_version = next(line.removeprefix("Build version ") for line in xcode_version.splitlines()
                         if line.startswith("Build version "))
    resources_directory.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="budsbar-intents-") as temporary:
        work = Path(temporary)
        description_path = bin_directory / "description.json"
        if description_path.is_file():
            # The native SwiftPM backend used by the project's supported Swift 6.2
            # does not preserve const values. Reuse its actual module compile plan.
            description = json.loads(description_path.read_text())
            commands = [c for c in description["swiftCommands"].values()
                        if c["moduleName"] == "BudsBar"]
            if len(commands) != 1:
                raise RuntimeError("Expected the one built SwiftPM BudsBar module")
            command = commands[0]
            sources = [Path(p) for p in command["sources"]]
            flags = frontend_arguments(command["otherArguments"])
            target = flags[flags.index("-target") + 1]
            if "-sdk" in flags:
                sdk = Path(flags[flags.index("-sdk") + 1])
            # Direct -frontend invocation bypasses the driver's macro search paths.
            # Use the SDK and compiler from this build, keeping SwiftPM's CLT flags.
            for usr in (sdk.parent.parent / "usr", Path(command["executable"]).parent.parent):
                plugins = usr / "lib/swift/host/plugins"
                if plugins.is_dir() and str(plugins) not in flags:
                    flags.extend(["-plugin-path", str(plugins)])
            protocols = work / "protocols.json"
            protocols.write_text(json.dumps(["AppIntent", "AppEntity", "EntityQuery", "AppEnum", "AppShortcutsProvider"]))
            value_paths = [work / "BudsBar.swiftconstvalues"]
            invocation = [command["executable"], "-frontend", "-emit-module",
                          "-module-name", "BudsBar", "-I", command["importPath"], *flags,
                          "-const-gather-protocols-file", str(protocols),
                          "-emit-const-values-path", str(value_paths[0]),
                          *map(str, sources), "-o", str(work / "BudsBar.swiftmodule")]
            subprocess.run(invocation, check=True)
        else:
            # Current SwiftPM swiftbuild already extracts values from the built
            # module. Use those exact products rather than compiling it again.
            intermediates = bin_directory.parent.parent / "Intermediates.noindex"
            value_paths = [p for p in intermediates.rglob("*.swiftconstvalues")
                           if bin_directory.name in p.parts and "BudsBar-p.build" in p.parts]
            if not value_paths:
                raise RuntimeError("Built BudsBar compile-time values are missing")
            records = [r for p in value_paths for r in json.loads(p.read_text())]
            sources = sorted({Path(r["file"]).resolve() for r in records if r.get("file")})
            target = "arm64-apple-macos26.0"
        if not sources or any(not p.is_file() for p in sources):
            raise RuntimeError("Built module sources are unavailable")
        records = [r for p in value_paths for r in json.loads(p.read_text())]
        if not any("AppIntents.AppIntent" in r.get("conformances", []) for r in records):
            raise RuntimeError("Compiler extracted no AppIntent conformances")
        source_list = work / "sources.txt"
        source_list.write_text("\n".join(map(str, sources)) + "\n")
        values_list = work / "values.txt"
        values_list.write_text("\n".join(map(str, value_paths)) + "\n")
        subprocess.run([str(processor), "--output", str(resources_directory),
                        "--toolchain-dir", str(toolchain), "--module-name", "BudsBar",
                        "--sdk-root", str(sdk), "--xcode-version", build_version,
                        "--platform-family", "macOS", "--deployment-target", "26.0",
                        "--target-triple", target, "--source-file-list", str(source_list),
                        "--swift-const-vals-list", str(values_list)], check=True)
    metadata = resources_directory / "Metadata.appintents" / "extract.actionsdata"
    extracted = json.loads(metadata.read_text())
    if not extracted.get("actions"):
        raise RuntimeError("Generated App Intents metadata contains no actions")
    print(f"Generated system App Intents metadata for {len(extracted['actions'])} actions.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bin_directory", type=Path)
    parser.add_argument("resources_directory", type=Path)
    args = parser.parse_args()
    generate(args.bin_directory.resolve(), args.resources_directory.resolve())

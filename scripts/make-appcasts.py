#!/usr/bin/env python3
"""从两个已签名的 DMG 生成各自的 Sparkle 更新清单。私钥始终由钥匙串管理。"""
import html
import plistlib
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from email.utils import format_datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
RELEASES = "https://github.com/llwmeme-ai/LaunchNova/releases"
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NS)


def run(*command):
    return subprocess.check_output(command, text=True).strip()


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def verify_image(path, arch, info):
    run("hdiutil", "verify", "-quiet", path)
    with tempfile.TemporaryDirectory() as temp:
        # 挂载点单独创建，清理临时目录前先卸载只读磁盘。
        mount = Path(temp) / "disk"
        run("hdiutil", "attach", "-readonly", "-nobrowse", "-quiet", "-mountpoint", mount, path)
        try:
            app = mount / "LaunchNova.app"
            run("codesign", "--verify", "--deep", "--strict", app)
            main = app / "Contents" / "MacOS" / "LaunchNova"
            check(run("lipo", "-archs", main) == arch, f"{path.name} 主程序架构不匹配")
            contents = app / "Contents"
            packaged = plistlib.loads((contents / "Info.plist").read_bytes())
            check(packaged == info, f"{path.name} 与当前版本的 Info.plist 不符")
            for locale in ("zh-Hans", "en"):
                run("plutil", "-lint", contents / "Resources" / (locale + ".lproj") / "Localizable.strings")
            framework = contents / "Frameworks" / "Sparkle.framework" / "Sparkle"
            run("lipo", "-verify_arch", arch, framework)
        finally:
            run("hdiutil", "detach", "-quiet", mount)


def make_feed(arch, info, notes, tools, output):
    version = info["CFBundleShortVersionString"]
    bundle = info["CFBundleIdentifier"]
    image = DIST / f"LaunchNova-{version}-{arch}.dmg"
    check(image.is_file(), f"未找到 {image}")
    feed = output / f"appcast-{arch}.xml"
    url_key = "SUFeedURL" if arch == "arm64" else "LaunchNovaIntelFeedURL"
    check(info[url_key] == f"{RELEASES}/latest/download/{feed.name}", f"{arch} 的更新源配置不匹配")
    verify_image(image, arch, info)
    signer = [tools / "sign_update", "--account", bundle]
    signature = run(*signer, "-p", image)
    run(*signer, "--verify", image, signature)

    root = ET.Element("rss", version="2.0")
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = "LaunchNova"
    ET.SubElement(channel, f"{{{NS}}}bundleIdentifier").text = bundle
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"LaunchNova {version}"
    ET.SubElement(item, "pubDate").text = format_datetime(datetime.now(timezone.utc))
    ET.SubElement(item, "description").text = "<ul>" + "".join(
        f"<li>{html.escape(line)}</li>" for line in notes
    ) + "</ul>"
    for name, key in (("version", "CFBundleVersion"), ("shortVersionString", "CFBundleShortVersionString"),
                      ("minimumSystemVersion", "LSMinimumSystemVersion")):
        ET.SubElement(item, f"{{{NS}}}{name}").text = info[key]
    ET.SubElement(item, "enclosure", {
        "url": f"{RELEASES}/download/v{version}/{image.name}",
        "type": "application/octet-stream", "length": str(image.stat().st_size),
        f"{{{NS}}}edSignature": signature,
    })
    ET.ElementTree(root).write(feed, encoding="utf-8", xml_declaration=True)
    run(*signer, feed)
    run(*signer, "--verify", feed)
    print(f"{arch} 安装包和更新清单已通过校验")


def main():
    info = plistlib.loads((ROOT / "Resources" / "Info.plist").read_bytes())
    tools = list((ROOT / ".build" / "artifacts").glob("*/Sparkle/bin"))
    check(len(tools) == 1, "请先从当前源码构建两个架构的安装包")
    public_key = run(tools[0] / "generate_keys", "--account", info["CFBundleIdentifier"], "-p")
    check(public_key == info["SUPublicEDKey"], "钥匙串中的签名密钥与应用内公钥不匹配，已停止生成")
    heading = "### v" + info["CFBundleShortVersionString"]
    lines = (ROOT / "README.md").read_text(encoding="utf-8").splitlines()
    check(heading in lines, f"README.md 缺少 {heading}")
    notes = []
    for line in lines[lines.index(heading) + 1:]:
        if line.startswith("#"):
            break
        if line.startswith("- "):
            notes.append(line[2:])
    check(notes, "请在当前版本的标题下添加更新说明列表")
    # 两个架构都完成校验后再替换待发布文件。
    with tempfile.TemporaryDirectory(dir=DIST) as temp:
        for arch in ("arm64", "x86_64"):
            make_feed(arch, info, notes, tools[0], Path(temp))
        for feed in Path(temp).glob("appcast-*.xml"):
            feed.replace(DIST / feed.name)


if __name__ == "__main__":
    main()

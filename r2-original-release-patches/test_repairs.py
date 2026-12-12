#!/usr/bin/env python3
"""Static regression checks for the build60 crash fixes."""
from pathlib import Path
import importlib.util, struct, zipfile

ROOT = Path(__file__).resolve().parents[1]

def read(rel):
    return (ROOT / rel).read_text()

share = read("src/ios/Views/Chat/MinisShareSheet.swift")
compat = read("src/ios/Shared/Compat/CompatShareLink.swift")
chat_preview = read("src/ios/Views/Chat/ChatShareSelectionView.swift")
chat_view = read("src/ios/Views/Chat/AIChatView/AIChatView.swift")
chat_link = read("src/ios/Views/Chat/AIChatView/AIChatView+LinkAndDrop.swift")
file_browser = read("src/ios/Views/Rootfs/FileBrowserView.swift")
concurrent = read("src/ios/Agent/Chat/AIChatViewModel+ConcurrentTools.swift")

assert "controller.excludedActivityTypes = [.airDrop]" in share
assert "if #available(iOS 16.4, *)" in compat
assert "MinisSharePolicy.controller(items: items)" in compat
assert "CGPDFDocument(url as CFURL)" in share and "maxPixels: CGFloat = 1800" in share
assert "private static func renderPage(url: URL" in share
assert "private static func render(url: URL, scale:" not in share
assert "PDFView" not in chat_preview and "PDFDocument" not in chat_preview
assert "PDFDocument(url: url)" not in read("src/ios/Views/Chat/ChatExportRenderer.swift")
assert "pdfTextSample(dest)" in read("src/ios/Views/Chat/ChatExportRenderer.swift")
assert "MinisPDFPreviewSheet(url: fileURL)" in chat_view
assert 'if ext == "pdf"' in chat_link and "previewPDFFile = fileURL" in chat_link
assert 'resolved.pathExtension.lowercased() == "pdf"' in file_browser
assert "handle.read(upToCount: 8 * 1024 * 1024)" in file_browser
assert "messages.indices.contains(msgIdx)" in concurrent
assert "messages[msgIdx].blocks.indices.contains(blockIdx)" in concurrent
assert "blockIdx < messages[blockIdx].blocks.count" not in concurrent

spec = importlib.util.spec_from_file_location("repair_build60", ROOT / "r2-original-release-patches/repair_build60.py")
module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
with zipfile.ZipFile("/var/minis/attachments/uploads/MinisPro-build60-r2-original.ipa") as z:
    binary = bytearray(z.read(module.MAIN))
changes = module.patch_binary(binary)
expected = [0xaa1a03e0]
actual = [struct.unpack_from("<I", binary, off)[0] for off, *_ in module.PATCHES]
assert actual == expected, [hex(x) for x in actual]
assert len(changes) == 1
print("PASS: AirDrop excluded by centralized share policy")
print("PASS: PDF click/long-image preview use bounded Core Graphics rendering")
print("PASS: historical message/block index mix-up uses validated indices")
print("PASS: IPA patcher changes exactly one verified build60 instruction")

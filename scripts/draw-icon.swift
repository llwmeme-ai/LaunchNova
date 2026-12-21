#!/usr/bin/env swift
// 用 CoreGraphics 绘制克制精致的 LaunchNova 1024x1024 图标（深石墨到午夜蓝渐变 + 磨砂玻璃 3x3 网格 + 淡暖色 Nova 光点）
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("无法创建 CGContext")
}

// 1. 留白与 macOS 图标安全区（约 100px 边距，圆角矩形 824x824）
let inset: CGFloat = 100
let cardRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let cornerRadius: CGFloat = cardRect.width * 0.225
let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// 外投影
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.36))
ctx.addPath(cardPath)
ctx.setFillColor(CGColor(red: 0.09, green: 0.11, blue: 0.16, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// 2. 卡片渐变背景（深石墨色 -> 午夜蓝）
ctx.saveGState()
ctx.addPath(cardPath)
ctx.clip()

let bgColors = [
    CGColor(red: 0.15, green: 0.18, blue: 0.25, alpha: 1.0),
    CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 1.0)
] as CFArray
if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: []
    )
}

// 极柔和的顶部高光（模拟磨砂边缘反光）
let topGlowColors = [
    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.10),
    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0)
] as CFArray
if let glow = CGGradient(colorsSpace: colorSpace, colors: topGlowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: size * 0.5, y: cardRect.maxY + 40),
        startRadius: 20,
        endCenter: CGPoint(x: size * 0.5, y: cardRect.maxY - 220),
        endRadius: 520,
        options: []
    )
}

// 3. 中央 3x3 磨砂玻璃圆角小方块网格
let gridSize: CGFloat = 516
let gap: CGFloat = 36
let cellSize: CGFloat = (gridSize - gap * 2) / 3.0
let cellRadius: CGFloat = cellSize * 0.28
let startX = (size - gridSize) / 2.0
let startY = (size - gridSize) / 2.0

for row in 0..<3 {
    for col in 0..<3 {
        let x = startX + CGFloat(col) * (cellSize + gap)
        let y = startY + CGFloat(2 - row) * (cellSize + gap)
        let cellRect = CGRect(x: x, y: y, width: cellSize, height: cellSize)
        let cellPath = CGPath(roundedRect: cellRect, cornerWidth: cellRadius, cornerHeight: cellRadius, transform: nil)

        let isNovaCell = (row == 0 && col == 2) // 右上角一颗克制的淡暖色 Nova 微光

        if isNovaCell {
            // 极克制的暖色光晕
            ctx.saveGState()
            let haloColors = [
                CGColor(red: 1.0, green: 0.84, blue: 0.58, alpha: 0.36),
                CGColor(red: 1.0, green: 0.78, blue: 0.45, alpha: 0.0)
            ] as CFArray
            if let halo = CGGradient(colorsSpace: colorSpace, colors: haloColors, locations: [0.0, 1.0]) {
                let center = CGPoint(x: cellRect.midX, y: cellRect.midY)
                ctx.drawRadialGradient(halo, startCenter: center, startRadius: 10, endCenter: center, endRadius: cellSize * 1.15, options: [])
            }
            ctx.restoreGState()
        }

        // 瓦片底色与渐变
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
        ctx.addPath(cellPath)
        ctx.setFillColor(isNovaCell
            ? CGColor(red: 0.98, green: 0.88, blue: 0.72, alpha: 0.92)
            : CGColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 0.20))
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(cellPath)
        ctx.clip()
        let tileColors: CFArray = isNovaCell ? [
            CGColor(red: 1.0, green: 0.94, blue: 0.82, alpha: 0.98),
            CGColor(red: 0.95, green: 0.76, blue: 0.52, alpha: 0.92)
        ] as CFArray : [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.30),
            CGColor(red: 0.78, green: 0.84, blue: 0.95, alpha: 0.14)
        ] as CFArray
        if let tg = CGGradient(colorsSpace: colorSpace, colors: tileColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                tg,
                start: CGPoint(x: cellRect.minX, y: cellRect.maxY),
                end: CGPoint(x: cellRect.maxX, y: cellRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // 精细玻璃高光描边
        ctx.saveGState()
        ctx.addPath(cellPath)
        ctx.setLineWidth(2.0)
        ctx.setStrokeColor(isNovaCell
            ? CGColor(red: 1.0, green: 0.98, blue: 0.92, alpha: 0.65)
            : CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.24))
        ctx.strokePath()
        ctx.restoreGState()
    }
}

// 4. 外卡片细内描边（高级玻璃边缘质感）
ctx.addPath(cardPath)
ctx.setLineWidth(3.0)
ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16))
ctx.strokePath()
ctx.restoreGState()

// 输出 PNG
guard let image = ctx.makeImage() else { fatalError("无法生成图像") }
let rep = NSBitmapImageRep(cgImage: image)
guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("无法编码 PNG") }

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/icon-1024.png"
try data.write(to: URL(fileURLWithPath: outPath))
print("已绘制图标：\(outPath)")

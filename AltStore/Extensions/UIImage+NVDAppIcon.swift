//
//  UIImage+NVDAppIcon.swift
//  SideStore (NVD)
//
//  NVD Sideload 1.0 build 4: UIImage(named: "AppIcon") tra ve nil —
//  app icon set trong Assets.car khong tra qua image lookup (chi he
//  thong doc qua CFBundleIcons). File icon 60x60 (AppIcon60x60@2x.png)
//  nam long trong bundle nen doc duoc truc tiep — the ho so build 3
//  dung "AppIcon" tran nen khong hien logo lon. SplashView /
//  OnboardingView da dung chuoi fallback nay; dua ve 1 cho dung chung.
//

import UIKit

extension UIImage
{
    /// Logo lon xanh cua app (the ho so, man cho, onboarding).
    /// Tra ve nil chi khi ca 3 nguon deu khong co — khong xay ra voi
    /// ban build chuan vi AppIcon60x60 luon co trong bundle.
    static func nvdAppIcon() -> UIImage?
    {
        UIImage(named: "AppIcon") ?? UIImage(named: "AppIcon60x60") ?? UIImage(systemName: "app.fill")
    }
}

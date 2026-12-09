//
//  InstalledAppsCollectionHeaderView.swift
//  AltStore
//
//  Created by Riley Testut on 3/9/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//
//  NVD Sideload 1.0 build 2: header dang dashboard card thay cho
//  dong tieu de tran kieu SideStore — the nen Doom co bo cong,
//  tieu de lon + dong tom tat phu (so app / so het han / han som
//  nhat, do MyAppsViewController dien), nut "Gia han tat ca" dang
//  pill accent noi bat ben phai. Header Inactive dung chung class
//  nhung khong co dong phu va nut tro ve dang icon tran.

@preconcurrency import UIKit

final class InstalledAppsCollectionHeaderView: UICollectionReusableView
{
    let textLabel: UILabel
    let subtitleLabel: UILabel
    let button: UIButton
    private let cardView: UIView

    override init(frame: CGRect)
    {
        self.cardView = UIView()
        self.cardView.translatesAutoresizingMaskIntoConstraints = false
        self.cardView.backgroundColor = .nvdDoomCard
        self.cardView.layer.cornerRadius = 14
        self.cardView.layer.masksToBounds = true

        self.textLabel = UILabel()
        self.textLabel.translatesAutoresizingMaskIntoConstraints = false
        self.textLabel.font = UIFont.systemFont(ofSize: 24, weight: .bold)
        self.textLabel.accessibilityTraits.insert(.header)

        self.subtitleLabel = UILabel()
        self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        self.subtitleLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        self.subtitleLabel.textColor = .secondaryLabel
        self.subtitleLabel.numberOfLines = 2

        self.button = UIButton(type: .system)
        self.button.translatesAutoresizingMaskIntoConstraints = false
        self.button.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .semibold)

        super.init(frame: frame)

        self.addSubview(self.cardView)
        self.cardView.addSubview(self.textLabel)
        self.cardView.addSubview(self.subtitleLabel)
        self.cardView.addSubview(self.button)

        NSLayoutConstraint.activate([
            self.cardView.leadingAnchor.constraint(equalTo: self.layoutMarginsGuide.leadingAnchor),
            self.cardView.trailingAnchor.constraint(equalTo: self.layoutMarginsGuide.trailingAnchor),
            self.cardView.topAnchor.constraint(equalTo: self.topAnchor),
            self.cardView.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: -6),

            self.textLabel.leadingAnchor.constraint(equalTo: self.cardView.leadingAnchor, constant: 14),
            self.textLabel.topAnchor.constraint(equalTo: self.cardView.topAnchor, constant: 10),

            self.subtitleLabel.leadingAnchor.constraint(equalTo: self.cardView.leadingAnchor, constant: 14),
            self.subtitleLabel.topAnchor.constraint(equalTo: self.textLabel.bottomAnchor, constant: 2),
            self.subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: self.button.leadingAnchor, constant: -8),
            self.subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: self.cardView.bottomAnchor, constant: -10),

            self.button.trailingAnchor.constraint(equalTo: self.cardView.trailingAnchor, constant: -12),
            self.button.centerYAnchor.constraint(equalTo: self.cardView.centerYAnchor),
        ])

        self.preservesSuperviewLayoutMargins = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Nut "Gia han tat ca" dang pill accent — chi dung cho header Active.
    func styleAsProminentRefreshButton()
    {
        self.button.setImage(nil, for: .normal)
        self.button.backgroundColor = .nvdDoomAccent
        // NVD Sideload 1.0 build 5: chu tren nen accent dung mau on-accent
        // (trang light / #0B1E13 dark) thay vi trang co dinh.
        self.button.setTitleColor(.nvdDoomOnAccent, for: .normal)
        self.button.layer.cornerRadius = 15
        self.button.layer.masksToBounds = true
        // NVD Sideload 1.0 build 4: khong bao gio bop pill hep hon tieu
        // de — nut "Gia han tat ca" bi cat chu thanh "G…a" o build 3.
        self.button.setContentCompressionResistancePriority(.required, for: .horizontal)
        self.button.contentEdgeInsets = UIEdgeInsets(top: 7, left: 14, bottom: 7, right: 14)
        if self.button.subviews.first(where: { $0 is NVDUIKitBeamView }) == nil
        {
            NVDUIKitBeamView.add(to: self.button, shape: .capsule)
        }
    }

    /// Tra nut ve dang icon tran — dung cho header Inactive.
    func styleAsPlainIconButton()
    {
        self.button.backgroundColor = .clear
        self.button.setTitleColor(.nvdDoomAccent, for: .normal)
        self.button.layer.cornerRadius = 0
        self.button.contentEdgeInsets = .zero
    }
}

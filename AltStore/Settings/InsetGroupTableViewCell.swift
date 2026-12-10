//
//  InsetGroupTableViewCell.swift
//  AltStore
//
//  Created by Riley Testut on 8/31/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit

extension InsetGroupTableViewCell
{
    @objc enum Style: Int
    {
        case single
        case top
        case middle
        case bottom
    }
}

class InsetGroupTableViewCell: UITableViewCell
{
#if !TARGET_INTERFACE_BUILDER
    @IBInspectable var style: Style = .single {
        didSet {
            self.update()
        }
    }
#else
    @IBInspectable var style: Int = 0
#endif
    
    @IBInspectable var isSelectable: Bool = false
    
    private let separatorView = UIView()
    private let insetView = UIView()
    
    /// Beam viền Doom cho hàng nhóm. Chỉ tạo lại beam khi style đổi
    /// (tránh reset animation khi cell highlight/select gọi update()).
    private var beamView: NVDUIKitBeamView?
    private var beamStyle: Style?
    
    /// Ràng buộc lề trái của đường kẻ — đổi được khi hàng có icon.
    private var separatorLeadingConstraint: NSLayoutConstraint?
    
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?)
    {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.setup()
    }
    
    required init?(coder: NSCoder)
    {
        super.init(coder: coder)
    }

    override func awakeFromNib()
    {
        super.awakeFromNib()
        self.setup()
    }
    
    private func setup()
    {
        self.selectionStyle = .none
        
        self.separatorView.translatesAutoresizingMaskIntoConstraints = false
        // NVD Sideload 1.0 build 5: duong ke + nen the dung mau adaptive
        // (trang co dinh 0.25/0.55 doc khong ro o light mode).
        self.separatorView.backgroundColor = .nvdDoomSeparator
        self.addSubview(self.separatorView)
        
        self.insetView.layer.masksToBounds = true
        self.insetView.layer.cornerRadius = 16
        
        self.insetView.backgroundColor = .nvdDoomCard
        self.backgroundColor = nil
        
        self.addSubview(self.insetView, pinningEdgesWith: UIEdgeInsets(top: 0, left: 15, bottom: 0, right: 15))
        self.sendSubviewToBack(self.insetView)
        
        let separatorLeadingConstraint = self.separatorView.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 30)
        self.separatorLeadingConstraint = separatorLeadingConstraint
        NSLayoutConstraint.activate([separatorLeadingConstraint,
                                     self.separatorView.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -30),
                                     self.separatorView.bottomAnchor.constraint(equalTo: self.bottomAnchor),
                                     self.separatorView.heightAnchor.constraint(equalToConstant: 1)])
        
        self.update()
    }
    
    override func setSelected(_ selected: Bool, animated: Bool)
    {
        super.setSelected(selected, animated: animated)
        
        if animated
        {
            UIView.animate(withDuration: 0.4) {
                self.update()
            }
        }
        else
        {
            self.update()
        }
    }
    
    override func setHighlighted(_ highlighted: Bool, animated: Bool)
    {
        super.setHighlighted(highlighted, animated: animated)
        
        if animated
        {
            UIView.animate(withDuration: 0.4) {
                self.update()
            }
        }
        else
        {
            self.update()
        }
    }
    
    /// NVD Sideload 1.0 build 3: căn đường kẻ phân cách theo icon hàng —
    /// có icon thì kẻ bắt đầu sau icon (60, ngang lề chữ), không icon thì
    /// kẻ bắt đầu sau lề chữ (30) như gốc.
    func setSeparatorAlignedWithIcon(_ hasIcon: Bool)
    {
        self.separatorLeadingConstraint?.constant = hasIcon ? 60 : 30
    }

    /// NVD Sideload 1.0 build 4: icon hang cho cell Custom (nhan tu ve).
    /// Cell Custom khong co textLabel he thong nen cell.imageView mac dinh
    /// (dat o goc trai, khong biet nhan tu ve) de len nhan — loi thay ro
    /// o build 3 ("Gia han nen" bi de len "Gi"). Ham nay dung UIImageView
    /// rieng dat dung le trai cua nhan (x=30).
    /// NVD Sideload 1.0 build 5: BO co che day nhan bang code cua build 4
    /// (tim leading constraint tren contentView roi +30) — tren 2 hang
    /// cong tac tim KHONG thay constraint nen `if let` im lang bo qua,
    /// icon van o x=30 de len nhan o x=30. Tu build 5 khoang cach 30pt
    /// duoc dong truc tiep vao storyboard (constant cua leading
    /// constraint nhan = 30 cho MOI cell Custom), ham nay chi dat icon.
    /// Cell co textLabel he thong (Value1/Default) van dung cell.imageView
    /// nhu cu — khong goi ham nay cho cac cell do.
    private var nvdRowIconView: UIImageView?

    func setRowIcon(_ image: UIImage?, tintColor: UIColor = .nvdDoomAccent)
    {
        if let image
        {
            let iconView: UIImageView
            if let existing = self.nvdRowIconView
            {
                iconView = existing
            }
            else
            {
                iconView = UIImageView()
                iconView.translatesAutoresizingMaskIntoConstraints = false
                iconView.contentMode = .scaleAspectFit
                self.contentView.addSubview(iconView)
                NSLayoutConstraint.activate([
                    iconView.leadingAnchor.constraint(equalTo: self.contentView.layoutMarginsGuide.leadingAnchor),
                    iconView.centerYAnchor.constraint(equalTo: self.contentView.centerYAnchor),
                    iconView.widthAnchor.constraint(equalToConstant: 22),
                    iconView.heightAnchor.constraint(equalToConstant: 22),
                ])
                self.nvdRowIconView = iconView
            }
            iconView.image = image
            iconView.tintColor = tintColor
        }
        else
        {
            self.nvdRowIconView?.removeFromSuperview()
            self.nvdRowIconView = nil
        }
    }
}

private extension InsetGroupTableViewCell
{
    func update()
    {
        switch self.style
        {
        case .single:
            self.insetView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            self.separatorView.isHidden = true
            
        case .top:
            self.insetView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            self.separatorView.isHidden = false
            
        case .middle:
            self.insetView.layer.maskedCorners = []
            self.separatorView.isHidden = false
            
        case .bottom:
            self.insetView.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            self.separatorView.isHidden = true
        }
        
        if self.isSelectable && (self.isHighlighted || self.isSelected)
        {
            self.insetView.backgroundColor = .nvdDoomCardSelected
        }
        else
        {
            self.insetView.backgroundColor = .nvdDoomCard
        }
        
        // Beam cho mọi hàng nhóm — hình beam khớp đúng góc bo của hàng:
        // .top chỉ bo 2 góc trên, .middle không bo, .bottom chỉ bo 2 góc
        // dưới, .single bo 4 góc. Beam ôm theo viền bo tròn đã sửa, không
        // bo vuông, không bị cắt (beam nằm trong insetView có
        // masksToBounds + maskedCorners giống hệt). Chỉ tạo lại beam khi
        // style đổi để không reset animation khi cell highlight/select.
        if self.beamStyle != self.style
        {
            self.beamView?.removeFromSuperview()
            self.beamView = nil

            let corners: UIRectCorner
            switch self.style
            {
            case .single: corners = .allCorners
            case .top: corners = [.topLeft, .topRight]
            case .middle: corners = []
            case .bottom: corners = [.bottomLeft, .bottomRight]
            }

            let beam = NVDUIKitBeamView(shape: .corners(radius: 16, corners: corners))
            beam.translatesAutoresizingMaskIntoConstraints = false
            self.insetView.addSubview(beam)
            NSLayoutConstraint.activate([
                beam.topAnchor.constraint(equalTo: self.insetView.topAnchor),
                beam.bottomAnchor.constraint(equalTo: self.insetView.bottomAnchor),
                beam.leadingAnchor.constraint(equalTo: self.insetView.leadingAnchor),
                beam.trailingAnchor.constraint(equalTo: self.insetView.trailingAnchor),
            ])
            self.beamView = beam
            self.beamStyle = self.style
        }
    }
}

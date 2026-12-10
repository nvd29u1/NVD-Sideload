//
//  PillButton.swift
//  AltStore
//
//  Created by Riley Testut on 7/15/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit

extension PillButton
{
    static let minimumSize = CGSize(width: 77, height: 35)
    static let contentInsets = NSDirectionalEdgeInsets(top: 10.5, leading: 14, bottom: 10.5, trailing: 14)
}

extension PillButton
{
    enum Style
    {
        case pill
        case custom
    }

    enum DisplayState
    {
        case active(title: String, daysRemaining: Int)
        case crossSigned(title: String, daysRemaining: Int)
        case expired
        case revoked
        case neverExpires
    }
}

class PillButton: UIButton
{
    override var accessibilityValue: String? {
        get {
            guard self.progress != nil else { return super.accessibilityValue }
            return self.progressView.accessibilityValue
        }
        set { super.accessibilityValue = newValue }
    }
    
    var progress: Progress? {
        didSet {
            self.progressView.progress = Float(self.progress?.fractionCompleted ?? 0)
            self.progressView.observedProgress = self.progress
            
            let isUserInteractionEnabled = self.isUserInteractionEnabled
            // NVD Sideload 1.2 build 19: sóng Siri THAY vòng xoay —
            // không bao giờ hiện UIActivityIndicatorView đè trên sóng
            // trong nút pill lúc cài/gia hạn (nguyên tắc 4/12: thay
            // thế, không gộp lớp). Chỉ hiện sóng, không spinner.
            self.isIndicatingActivity = false
            if self.progress != nil
            {
                self.isUserInteractionEnabled = isUserInteractionEnabled
            }
            
            #if os(iOS)
            // NVD Sideload 1.0: sóng Siri THAY THẾ thanh tiến độ của nút
            // lúc cài/gia hạn/ký (nguyên tắc 4/12 — thay thế, không phủ
            // trang trí). Máy không chạy được shader Metal thì giữ lại
            // thanh tiến độ thường. Sóng chỉ hiện khi đang có tiến độ.
            self.updateProgressWave()
            #endif
            
            self.update()
        }
    }
    
    var progressTintColor: UIColor? {
        didSet {
            self.update()
        }
    }
    
    var borderColor: UIColor? {
        didSet {
            self.update()
        }
    }
    
    var borderWidth: CGFloat = 0 {
        didSet {
            self.update()
        }
    }
    
    var countdownDate: Date? {
        didSet {
            self.isEnabled = (self.countdownDate == nil)
            self.displayLink.isPaused = (self.countdownDate == nil)
            
            if self.countdownDate == nil
            {
                self.setTitle(nil, for: .disabled)
            }
        }
    }
    
    override var isIndicatingActivity: Bool {
        didSet {
            self.update()
        }
    }

    /// NVD Sideload 1.0 build 5: nut co nen accent adaptive (nut "Gia han
    /// tat ca" — nen #14663F light / #4CC38A dark) thi chu dung mau
    /// on-accent (trang light / #0B1E13 dark) thay vi trang co dinh.
    /// update() ghi de titleColor moi lan doi trang thai nen can co nay
    /// de giu. Cac pill trang thai app (nen refreshRed/Orange/Yellow/
    /// Green co dinh) KHONG dung co — chu trang tren nen do van dung.
    var nvdUseOnAccentTitle = false

    var style: Style = .pill {
        didSet {
            guard self.style != oldValue else { return }
            
            if self.style == .custom
            {
                // Reset insets for custom style.
                let size = self.fontSize ?? self.storyboardFontSize ?? 14
                let font = UIFont.boldSystemFont(ofSize: size)
                var config = self.configuration ?? UIButton.Configuration.plain()
                config.titleLineBreakMode = .byClipping
                config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
                config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { [weak self] incoming in
                    var outgoing = incoming
                    outgoing.font = font
                    if let self = self {
                        outgoing.foregroundColor = (self.progress == nil && !self.isIndicatingActivity) ? UIColor.white : UIColor.clear
                    }
                    return outgoing
                }
                self.configuration = config
            }
            
            self.update()
        }
    }

    override var intrinsicContentSize: CGSize {
        var size = super.intrinsicContentSize
        switch self.style {
        case .pill:
            size.width = max(size.width, PillButton.minimumSize.width)
            size.height = max(size.height, PillButton.minimumSize.height)
        case .custom:
            break
        }
        return size
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize
    {
        var size = super.sizeThatFits(size)
        
        switch self.style 
        {
        case .pill:
            size.width = max(size.width, PillButton.minimumSize.width)
            size.height = max(size.height, PillButton.minimumSize.height)
            
        case .custom: break
        }
        
        return size
    }
    
    var fontSize: CGFloat? {
        didSet {
            self.update()
        }
    }
    
    private var storyboardFontSize: CGFloat?
    
    private let progressView = UIProgressView(progressViewStyle: .default)
    
    #if os(iOS)
    /// Dải sóng Siri thay thanh tiến độ (chỉ iOS; tvOS giữ thanh thường).
    /// Tạo lười khi lần đầu có tiến độ và máy chạy được shader Metal.
    private var siriWaveView: UIView?
    private var siriWaveUnavailable = false
    
    private func updateProgressWave()
    {
        guard self.progress != nil else
        {
            self.siriWaveView?.isHidden = true
            self.progressView.isHidden = false
            return
        }
        if self.siriWaveUnavailable
        {
            self.progressView.isHidden = false
            return
        }
        if self.siriWaveView == nil
        {
            guard let waveView = nvd_siri_wave_view() else
            {
                self.siriWaveUnavailable = true
                self.progressView.isHidden = false
                return
            }
            waveView.isUserInteractionEnabled = false
            waveView.frame = self.bounds
            waveView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            self.addSubview(waveView)
            self.siriWaveView = waveView
        }
        self.siriWaveView?.isHidden = false
        self.progressView.isHidden = true
    }
    #endif
    
    private lazy var displayLink: CADisplayLink = {
        let displayLink = CADisplayLink(target: self, selector: #selector(PillButton.updateCountdown))
        displayLink.preferredFramesPerSecond = 15
        displayLink.isPaused = true
        displayLink.add(to: .main, forMode: .common)
        return displayLink
    }()
    
    private let dateComponentsFormatter: DateComponentsFormatter = {
        let dateComponentsFormatter = DateComponentsFormatter()
        dateComponentsFormatter.zeroFormattingBehavior = [.pad]
        dateComponentsFormatter.collapsesLargestUnit = false
        return dateComponentsFormatter
    }()
    
    deinit
    {
        self.displayLink.remove(from: .main, forMode: RunLoop.Mode.default)
    }
    
    override init(frame: CGRect)
    {
        super.init(frame: frame)
        
        self.initialize()
    }
    
    required init?(coder: NSCoder)
    {
        super.init(coder: coder)
    }
    
    override func awakeFromNib()
    {
        super.awakeFromNib()
        self.storyboardFontSize = self.titleLabel?.font.pointSize
        self.initialize()
    }
    
    private func initialize()
    {
        self.layer.masksToBounds = true
        self.accessibilityTraits.formUnion([.updatesFrequently, .button])
        
        self.activityIndicatorView.style = .medium
        self.activityIndicatorView.color = .white
        self.activityIndicatorView.isUserInteractionEnabled = false
        
        self.progressView.progress = 0
        self.progressView.trackImage = UIImage()
        self.progressView.isUserInteractionEnabled = false
        self.addSubview(self.progressView)
        
        self.update()
    }
    
    override func layoutSubviews()
    {
        super.layoutSubviews()
        
        self.progressView.bounds.size.width = self.bounds.width
        
        let scale = self.bounds.height / self.progressView.bounds.height
        
        self.progressView.transform = CGAffineTransform.identity.scaledBy(x: 1, y: scale)
        self.progressView.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        
        #if os(iOS)
        self.siriWaveView?.frame = self.bounds
        #endif
        
        self.layer.cornerRadius = self.bounds.midY
    }
    
    override func tintColorDidChange()
    {
        super.tintColorDidChange()
        
        self.update()
    }
}

extension PillButton {
    func configure(for installedApp: InstalledApp) {
        // NVD Sideload 1.0 build 4: dung chung dinh nghia "het han" hien
        // thi voi header (het han theo ngay HOAC chung chi het han).
        let isExpired = installedApp.isExpiredForDisplay
        let currentDate = Date()
        let expirationDate = installedApp.expirationDate
        
        // verboseLog("[PillButton] configure for app '\(installedApp.name)': status=\(installedApp.certificateStatus), certSerial=\(installedApp.certificateSerialNumber ?? "nil"), isExpired=\(isExpired)")
        
        if installedApp.certificateStatus == .revoked {
            self.setDisplayState(.revoked)
        } else if isExpired {
            self.setDisplayState(.expired)
        } else if expirationDate == .distantFuture {
            // NVD Sideload 1.0 build 12: bản cài vĩnh viễn (không có
            // profile) — không định dạng số ngày từ .distantFuture
            // (sẽ ra số ngày khổng lồ), hiện "Không hết hạn".
            self.setDisplayState(.neverExpires)
        } else {
            let formatter = DateComponentsFormatter()
            formatter.unitsStyle = .full
            formatter.allowedUnits = [.day, .hour, .minute]
            formatter.maximumUnitCount = 1
            let title = formatter.string(from: currentDate, to: expirationDate) ?? ""
            let days = Calendar.current.dateComponents([.day], from: currentDate, to: expirationDate).day ?? 0
            
            if case .valid(let isCrossSigned) = installedApp.certificateStatus, isCrossSigned {
                self.setDisplayState(.crossSigned(title: title, daysRemaining: days))
            } else {
                self.setDisplayState(.active(title: title, daysRemaining: days))
            }
        }
    }

    func resetDisplayState() {
        // verboseLog("[PillButton] resetDisplayState called")
        self.countdownDate = nil
        self.borderColor = nil
        self.borderWidth = 0
        self.progress = nil
        self.setTitle(nil, for: .normal)
        self.update()
    }

    func setDisplayState(_ state: DisplayState) {
        // verboseLog("[PillButton] setDisplayState called: \(state)")
        switch state {
        case .revoked:
            self.countdownDate = nil
            self.tintColor = .refreshRed
            self.borderColor = nil
            self.borderWidth = 0
            self.setTitle(NSLocalizedString("REVOKED", comment: ""), for: .normal)
            
        case .neverExpires:
            self.countdownDate = nil
            self.tintColor = .refreshGreen
            self.borderColor = nil
            self.borderWidth = 0
            self.setTitle(NSLocalizedString("NEVER_EXPIRES", comment: ""), for: .normal)
            
        case .expired:
            self.countdownDate = nil
            self.tintColor = .refreshRed
            self.borderColor = nil
            self.borderWidth = 0
            self.setTitle(NSLocalizedString("EXPIRED", comment: ""), for: .normal)
            
        case .active(let title, let daysRemaining):
            self.setTitle(title.uppercased(), for: .normal)
            self.borderColor = nil
            self.borderWidth = 0
            
            switch daysRemaining {
            case 2...3: self.tintColor = .refreshOrange
            case 4...5: self.tintColor = .refreshYellow
            case 6...: self.tintColor = .refreshGreen
            default: self.tintColor = .refreshRed
            }
            
        case .crossSigned(let title, let daysRemaining):
            self.setTitle(title.uppercased(), for: .normal)
            self.borderColor = .systemBlue
            self.borderWidth = 2.0
            
            switch daysRemaining {
            case 2...3: self.tintColor = .refreshOrange
            case 4...5: self.tintColor = .refreshYellow
            case 6...: self.tintColor = .refreshGreen
            default: self.tintColor = .refreshRed
            }
        }
        self.update()
    }
}

private extension PillButton
{
    func update()
    {
        if self.progress == nil && !self.isIndicatingActivity
        {
            // NVD Sideload 1.0 build 5: chu tren nen accent adaptive dung
            // nvdDoomOnAccent (xem nvdUseOnAccentTitle o tren).
            self.setTitleColor(self.nvdUseOnAccentTitle ? .nvdDoomOnAccent : .white, for: .normal)
            self.backgroundColor = self.tintColor
            self.progressView.progressTintColor = self.progressTintColor ?? self.tintColor
            self.layer.borderColor = self.borderColor?.cgColor
            self.layer.borderWidth = self.borderWidth
        }
        else
        {
            self.setTitleColor(.clear, for: .normal)
            self.setTitleColor(.clear, for: .disabled)
            self.backgroundColor = self.tintColor.withAlphaComponent(0.15)
            // NVD Sideload 1.0 build 5: spinner luc dang chay dung chinh
            // mau tint (nen luc nay chi la tint 15% rat nhat — spinner
            // trang co dinh gan nhu tang hinh o light mode).
            self.activityIndicatorView.color = self.tintColor
            self.progressView.progressTintColor = self.progressTintColor ?? self.tintColor
            self.layer.borderColor = nil
            self.layer.borderWidth = 0
        }
        
        // Update font after init because the original titleLabel is replaced.
        let size = self.fontSize ?? self.storyboardFontSize ?? 14
        let font = UIFont.boldSystemFont(ofSize: size)
        self.titleLabel?.font = font
        self.titleLabel?.adjustsFontSizeToFitWidth = false
        self.titleLabel?.numberOfLines = 1
        self.titleLabel?.lineBreakMode = .byClipping
        
        switch self.style
        {
        case .custom: break // Don't update insets in case client has updated them.
        case .pill:
            var config = self.configuration ?? UIButton.Configuration.plain()
            config.cornerStyle = .capsule
            config.titleLineBreakMode = .byClipping
            config.contentInsets = NSDirectionalEdgeInsets(
                top: Self.contentInsets.top,
                leading: Self.contentInsets.leading,
                bottom: Self.contentInsets.bottom,
                trailing: Self.contentInsets.trailing
            )
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { [weak self] incoming in
                var outgoing = incoming
                outgoing.font = font
                if let self = self {
                    outgoing.foregroundColor = (self.progress == nil && !self.isIndicatingActivity) ? UIColor.white : UIColor.clear
                }
                return outgoing
            }
            self.configuration = config
            self.layer.cornerRadius = self.bounds.height / 2
        }
    }
    

    @objc func updateCountdown()
    {
        guard let endDate = self.countdownDate else { return }
        
        let startDate = Date()
        
        let interval = endDate.timeIntervalSince(startDate)
        guard interval > 0 else {
            self.isEnabled = true
            return
        }
        
        let text: String?
        
        if interval < (1 * 60 * 60)
        {
            self.dateComponentsFormatter.unitsStyle = .positional
            self.dateComponentsFormatter.allowedUnits = [.minute, .second]
            
            text = self.dateComponentsFormatter.string(from: startDate, to: endDate)
        }
        else if interval < (2 * 24 * 60 * 60)
        {
            self.dateComponentsFormatter.unitsStyle = .positional
            self.dateComponentsFormatter.allowedUnits = [.hour, .minute, .second]
            
            text = self.dateComponentsFormatter.string(from: startDate, to: endDate)
        }
        else
        {
            self.dateComponentsFormatter.unitsStyle = .full
            self.dateComponentsFormatter.allowedUnits = [.day]
            
            let numberOfDays = endDate.numberOfCalendarDays(since: startDate)
            text = String(format: NSLocalizedString("%@ DAYS", comment: ""), NSNumber(value: numberOfDays))
        }
        
        if let text = text
        {            
            UIView.performWithoutAnimation {
                self.isEnabled = false
                self.setTitle(text, for: .disabled)
                self.layoutIfNeeded()
            }
        }
        else
        {
            self.isEnabled = true
        }
    }
}

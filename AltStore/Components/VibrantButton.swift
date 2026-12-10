//
//  VibrantButton.swift
//  AltStore
//
//  Created by Riley Testut on 3/22/23.
//  Copyright © 2023 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit

private let preferredFont = UIFont.boldSystemFont(ofSize: 14)

class VibrantButton: UIButton
{
    var title: String? {
        didSet {
            self.configuration?.title = self.title
        }
    }
    
    var image: UIImage? {
        didSet {
            self.configuration?.image = self.image
        }
    }
    
    var contentInsets: NSDirectionalEdgeInsets = .zero {
        didSet {
            self.configuration?.contentInsets = self.contentInsets
        }
    }
    
    override var isIndicatingActivity: Bool {
        didSet {
            self.updateConfiguration()
        }
    }
    
    private let vibrancyView = UIVisualEffectView(effect: nil)
    
    override init(frame: CGRect)
    {
        super.init(frame: frame)
        
        self.initialize()
    }
    
    required init?(coder: NSCoder)
    {
        super.init(coder: coder)
        
        self.initialize()
    }
    
    private func initialize()
    {
        #if !os(tvOS)
        let blurEffect = UIBlurEffect(style: .systemThinMaterial)
        let vibrancyEffect = UIVibrancyEffect(blurEffect: blurEffect, style: .fill) // .fill is more vibrant than .secondaryLabel
        #else
        let blurEffect = UIBlurEffect(style: .regular)
        let vibrancyEffect = UIVibrancyEffect(blurEffect: blurEffect)
        #endif
        
        var backgroundConfig = UIBackgroundConfiguration.clear()
        backgroundConfig.visualEffect = blurEffect

        var config = UIButton.Configuration.plain()
        config.cornerStyle = .capsule
        config.background = backgroundConfig
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { [weak self] (attributes) in
            var attributes = attributes
            attributes.font = preferredFont
            
            if let self, self.isIndicatingActivity
            {
                // Hide title when indicating activity, but without changing intrinsicContentSize.
                attributes.foregroundColor = UIColor.clear
            }
            
            return attributes
        }
        
        self.configuration = config
        
        self.vibrancyView.effect = vibrancyEffect
        self.vibrancyView.isUserInteractionEnabled = false
        self.addSubview(self.vibrancyView, pinningEdgesWith: .zero)
    }
    
    override func layoutSubviews()
    {
        super.layoutSubviews()
        
        self.layer.cornerRadius = self.bounds.midY
                
        // Make sure content subviews are inside self.vibrancyView.contentView.
        
        if let titleLabel = self.titleLabel, titleLabel.superview != self.vibrancyView.contentView
        {
            self.vibrancyView.contentView.addSubview(titleLabel)
        }
       
        if let imageView = self.imageView, imageView.superview != self.vibrancyView.contentView
        {
            self.vibrancyView.contentView.addSubview(imageView)
        }
        
        if self.activityIndicatorView.superview != self.vibrancyView.contentView
        {
            self.vibrancyView.contentView.addSubview(self.activityIndicatorView)
        }
        
    }
}

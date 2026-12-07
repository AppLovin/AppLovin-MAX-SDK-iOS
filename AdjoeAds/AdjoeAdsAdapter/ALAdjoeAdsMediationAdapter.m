//
//  ALAdjoeAdsMediationAdapter.m
//  Adapters
//
//  Created by Matthew Nguyen on 9/22/24.
//  Copyright © 2024 AppLovin. All rights reserved.
//

#import "ALAdjoeAdsMediationAdapter.h"
#import <AdjoeWaveSDK/AdjoeWaveSDK.h>

#define ADAPTER_VERSION @"1.9.1.0"

@interface ALAdjoeAdsMediationAdapterInterstitialAdDelegate : NSObject <AdjoeAdsInterstitialAdShowListener>
@property (nonatomic,   weak) ALAdjoeAdsMediationAdapter *parentAdapter;
@property (nonatomic,   copy) NSString *placementId;
@property (nonatomic, strong) id<MAInterstitialAdapterDelegate> delegate;
- (instancetype)initWithParentAdapter:(ALAdjoeAdsMediationAdapter *)parentAdapter
                          placementId:(NSString *)placementId
                            andNotify:(id<MAInterstitialAdapterDelegate>)delegate;
@end

@interface ALAdjoeAdsMediationAdapterRewardedAdDelegate : NSObject <AdjoeAdsRewardedAdShowListener>
@property (nonatomic,   weak) ALAdjoeAdsMediationAdapter *parentAdapter;
@property (nonatomic,   copy) NSString *placementId;
@property (nonatomic, strong) id<MARewardedAdapterDelegate> delegate;
@property (nonatomic, assign, getter=hasGrantedReward) BOOL grantedReward;
- (instancetype)initWithParentAdapter:(ALAdjoeAdsMediationAdapter *)parentAdapter
                          placementId:(NSString *)placementId
                            andNotify:(id<MARewardedAdapterDelegate>)delegate;
@end

@interface ALAdjoeAdsMediationAdapter ()

@property(nonatomic, strong) AdjoeAdsInterstitialAd *interstitialAd;
@property(nonatomic, strong) AdjoeAdsRewardedAd *rewardedAd;

@property (nonatomic, strong) ALAdjoeAdsMediationAdapterInterstitialAdDelegate *interstitialAdDelegate;
@property (nonatomic, strong) ALAdjoeAdsMediationAdapterRewardedAdDelegate *rewardedAdDelegate;

@end

@implementation ALAdjoeAdsMediationAdapter

static ALAtomicBoolean               *ALAdjoeAdsInitialized;
static MAAdapterInitializationStatus ALAdjoeAdsInitializationStatus = NSIntegerMin;

#pragma mark - Class Initialization

+ (void)initialize
{
    [super initialize];
    
    ALAdjoeAdsInitialized = [[ALAtomicBoolean alloc] init];
}

#pragma mark - MAAdapter Methods

- (void)initializeWithParameters:(id<MAAdapterInitializationParameters>)parameters completionHandler:(void (^)(MAAdapterInitializationStatus, NSString *_Nullable))completionHandler
{
    if ( [ALAdjoeAdsInitialized compareAndSet: NO update: YES] )
    {
        ALAdjoeAdsInitializationStatus = MAAdapterInitializationStatusInitializing;
        
        NSString *sdkHash = [parameters.serverParameters al_stringForKey: @"sdk_hash"];
        [self log: @"Initializing adjoe Ads SDK with SDK hash: %@", sdkHash];
        
        [AdjoeAds initializeWithSdkHash: sdkHash onComplete:^{
            [self log: @"adjoe Ads SDK initialized"];
            ALAdjoeAdsInitializationStatus = MAAdapterInitializationStatusInitializedUnknown;
            completionHandler( ALAdjoeAdsInitializationStatus, nil );
        }];
    }
    else
    {
        [self log: @"adjoe Ads SDK attempted initialization already"];
        completionHandler( ALAdjoeAdsInitializationStatus, nil );
    }
}

- (NSString *)SDKVersion
{
    return [AdjoeAds getVersion];
}

- (NSString *)adapterVersion
{
    return ADAPTER_VERSION;
}

- (void)destroy
{
    [self log: @"Destroy called for adapter %@", self];
    
    self.interstitialAd.delegate = nil;
    self.interstitialAd = nil;
    self.interstitialAdDelegate.delegate = nil;
    self.interstitialAdDelegate = nil;
    
    self.rewardedAd.delegate = nil;
    self.rewardedAd = nil;
    self.rewardedAdDelegate.delegate = nil;
    self.rewardedAdDelegate = nil;
}

#pragma mark - MASignalProvider Methods

- (void)collectSignalWithParameters:(id<MASignalCollectionParameters>)parameters andNotify:(id<MASignalCollectionDelegate>)delegate
{
    [self log: @"Collecting signal..."];
    
    [self updateUserConsentForParameters: parameters];
    
    [AdjoeAds getBidToken:^(NSString *bidToken) {
        [delegate didCollectSignal: bidToken];
    }];
}

#pragma mark - MAInterstitialAdapter Methods

- (void)loadInterstitialAdForParameters:(id<MAAdapterResponseParameters>)parameters andNotify:(id<MAInterstitialAdapterDelegate>)delegate
{
    NSString *placementId = parameters.thirdPartyAdPlacementIdentifier;
    [self log: @"Loading interstitial ad for placement id: %@...", placementId];
    
    [self updateUserConsentForParameters: parameters];
    
    [AdjoeAds loadInterstitialAdFromToken: parameters.bidResponse
                              placementId: placementId
                               onComplete:^(AdjoeAdsInterstitialAd *_Nullable ad, NSError *_Nullable error) {
        
        if ( error )
        {
            MAAdapterError *adapterError = [ALAdjoeAdsMediationAdapter toMaxError: error];
            [self log: @"Interstitial ad (%@) failed to load with error: %@", placementId, adapterError];
            [delegate didFailToLoadInterstitialAdWithError: adapterError];
            
            return;
        }
        
        if ( !ad )
        {
            [self log: @"Interstitial ad (%@) can't be nil", placementId];
            [delegate didFailToLoadInterstitialAdWithError: MAAdapterError.noFill];
            
            return;
        }
        
        [self log: @"Interstitial ad loaded for placement id: %@", placementId];
        
        self.interstitialAd = ad;
        
        self.interstitialAdDelegate = [[ALAdjoeAdsMediationAdapterInterstitialAdDelegate alloc] initWithParentAdapter: self
                                                                                                          placementId: placementId
                                                                                                            andNotify: delegate];
        self.interstitialAd.delegate = self.interstitialAdDelegate;
        
        [delegate didLoadInterstitialAd];
    }];
}

- (void)showInterstitialAdForParameters:(id<MAAdapterResponseParameters>)parameters andNotify:(id<MAInterstitialAdapterDelegate>)delegate
{
    NSString *placementId = parameters.thirdPartyAdPlacementIdentifier;
    [self log: @"Showing interstitial ad for placement id: %@...", placementId];
    
    if ( [self.interstitialAd isAdAvailable] )
    {
        UIViewController *presentingViewController = parameters.presentingViewController ?: [ALUtils topViewControllerFromKeyWindow];
        [self.interstitialAd showWithViewController: presentingViewController];
    }
    else
    {
        [self log: @"Unable to show interstitial ad for placement id: %@ - ad unavailable", placementId];
        [delegate didFailToDisplayInterstitialAdWithError: [MAAdapterError errorWithAdapterError: MAAdapterError.adDisplayFailedError
                                                                        mediatedNetworkErrorCode: MAAdapterError.adNotReady.code
                                                                     mediatedNetworkErrorMessage: MAAdapterError.adNotReady.message]];
    }
}

#pragma mark - MARewardedAdapter Methods

- (void)loadRewardedAdForParameters:(id<MAAdapterResponseParameters>)parameters andNotify:(id<MARewardedAdapterDelegate>)delegate
{
    NSString *placementId = parameters.thirdPartyAdPlacementIdentifier;
    [self log: @"Loading rewarded ad for placement id: %@...", placementId];
    
    [self updateUserConsentForParameters: parameters];
    
    [AdjoeAds loadRewardedAdFromToken: parameters.bidResponse
                          placementId: placementId
                           onComplete:^(AdjoeAdsRewardedAd *_Nullable ad, NSError *_Nullable error) {
        
        if ( error )
        {
            MAAdapterError *adapterError = [ALAdjoeAdsMediationAdapter toMaxError: error];
            [self log: @"Rewarded ad (%@) failed to load with error: %@", placementId, adapterError];
            [delegate didFailToLoadRewardedAdWithError: adapterError];
            
            return;
        }
        
        if ( !ad )
        {
            [self log: @"Rewarded ad (%@) can't be nil", placementId];
            [delegate didFailToLoadRewardedAdWithError: MAAdapterError.noFill];
            
            return;
        }
        
        [self log: @"Rewarded ad loaded for placement id: %@", placementId];
        
        self.rewardedAd = ad;
        
        self.rewardedAdDelegate = [[ALAdjoeAdsMediationAdapterRewardedAdDelegate alloc] initWithParentAdapter: self
                                                                                                  placementId: placementId
                                                                                                    andNotify: delegate];
        self.rewardedAd.delegate = self.rewardedAdDelegate;
        
        [delegate didLoadRewardedAd];
    }];
}

- (void)showRewardedAdForParameters:(id<MAAdapterResponseParameters>)parameters andNotify:(id<MARewardedAdapterDelegate>)delegate
{
    NSString *placementId = parameters.thirdPartyAdPlacementIdentifier;
    [self log: @"Showing rewarded ad for placement id: %@...", placementId];
    
    [self configureRewardForParameters: parameters];
    
    if ( [self.rewardedAd isAdAvailable] )
    {
        UIViewController *presentingViewController = parameters.presentingViewController ?: [ALUtils topViewControllerFromKeyWindow];
        [self.rewardedAd showWithViewController: presentingViewController];
    }
    else
    {
        [self log: @"Unable to show rewarded ad for placement id: %@ - ad unavailable", placementId];
        [delegate didFailToDisplayRewardedAdWithError: [MAAdapterError errorWithAdapterError: MAAdapterError.adDisplayFailedError
                                                                    mediatedNetworkErrorCode: MAAdapterError.adNotReady.code
                                                                 mediatedNetworkErrorMessage: MAAdapterError.adNotReady.message]];
    }
}

#pragma mark - Shared Methods

- (void)updateUserConsentForParameters:(id<MAAdapterParameters>)parameters
{
    NSNumber *hasUserConsent = [parameters hasUserConsent];
    if ( hasUserConsent != nil )
    {
        [AdjoeAds setHasUserConsent: hasUserConsent.boolValue];
    }
    
    NSNumber *isDoNotSell = [parameters isDoNotSell];
    if ( isDoNotSell != nil )
    {
        [AdjoeAds setDoNotSell: isDoNotSell.boolValue];
    }
}

+ (MAAdapterError *)toMaxError:(NSError *)adjoeError
{
    NSInteger adjoeErrorCode = adjoeError.code;
    MAAdapterError *adapterError = MAAdapterError.unspecified;
    switch ( adjoeErrorCode )
    {
        case AdjoeAdsErrorAdjoeAdsNotInitialized:
            adapterError = MAAdapterError.notInitialized;
            break;
        case AdjoeAdsErrorServerError:
            adapterError = MAAdapterError.serverError;
            break;
        case AdjoeAdsErrorAdUnableToLoad:
            adapterError = MAAdapterError.unspecified;
            break;
        case AdjoeAdsErrorAdExpired:
            adapterError = MAAdapterError.adExpiredError;
            break;
        case AdjoeAdsErrorAdUnableToShow:
            adapterError = MAAdapterError.adDisplayFailedError;
            break;
        case AdjoeAdsErrorAdNotLoaded:
            adapterError = MAAdapterError.adNotReady;
            break;
        case AdjoeAdsErrorNetworkError:
            adapterError = MAAdapterError.noConnection;
            break;
        case AdjoeAdsErrorPlacementTypeMismatch:
        case AdjoeAdsErrorPlacementIdMismatch:
            adapterError = MAAdapterError.invalidConfiguration;
            break;
    }
    
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [MAAdapterError errorWithCode: adapterError.errorCode
                             errorString: adapterError.errorMessage
                  thirdPartySdkErrorCode: adjoeErrorCode
               thirdPartySdkErrorMessage: adjoeError.localizedDescription];
#pragma clang diagnostic pop
}

@end

#pragma mark - Delegates

@implementation ALAdjoeAdsMediationAdapterInterstitialAdDelegate

- (instancetype)initWithParentAdapter:(ALAdjoeAdsMediationAdapter *)parentAdapter
                          placementId:(NSString *)placementId
                            andNotify:(id<MAInterstitialAdapterDelegate>)delegate
{
    self = [super init];
    if ( self )
    {
        self.parentAdapter = parentAdapter;
        self.placementId = placementId;
        self.delegate = delegate;
    }
    return self;
}

- (void)onAdDisplayed
{
    [self.parentAdapter log: @"Interstitial ad displayed for placement id: %@", self.placementId];
    [self.delegate didDisplayInterstitialAd];
}

- (void)onAdDisplayFailedWithError:(NSError *)error
{
    MAAdapterError *adapterError = [MAAdapterError errorWithAdapterError: MAAdapterError.adDisplayFailedError
                                                mediatedNetworkErrorCode: error.code
                                             mediatedNetworkErrorMessage: error.localizedDescription];
    [self.parentAdapter log: @"Interstitial ad (%@) failed to display with error: %@", self.placementId, adapterError];
    [self.delegate didFailToDisplayInterstitialAdWithError: adapterError];
}

- (void)onAdClicked
{
    [self.parentAdapter log: @"Interstitial ad click recorded for placement id: %@", self.placementId];
    [self.delegate didClickInterstitialAd];
}

- (void)onAdClosed
{
    [self.parentAdapter log: @"Interstitial ad hidden for placement id: %@", self.placementId];
    [self.delegate didHideInterstitialAd];
}

@end

@implementation ALAdjoeAdsMediationAdapterRewardedAdDelegate

- (instancetype)initWithParentAdapter:(ALAdjoeAdsMediationAdapter *)parentAdapter
                          placementId:(NSString *)placementId
                            andNotify:(id<MARewardedAdapterDelegate>)delegate
{
    self = [super init];
    if ( self )
    {
        self.parentAdapter = parentAdapter;
        self.placementId = placementId;
        self.delegate = delegate;
    }
    return self;
}

- (void)onAdDisplayed
{
    [self.parentAdapter log: @"Rewarded ad displayed for placement id: %@", self.placementId];
    [self.delegate didDisplayRewardedAd];
}

- (void)onAdDisplayFailedWithError:(NSError *)error
{
    MAAdapterError *adapterError = [MAAdapterError errorWithAdapterError: MAAdapterError.adDisplayFailedError
                                                mediatedNetworkErrorCode: error.code
                                             mediatedNetworkErrorMessage: error.localizedDescription];
    [self.parentAdapter log: @"Rewarded ad (%@) failed to display with error: %@", self.placementId, adapterError];
    [self.delegate didFailToDisplayRewardedAdWithError: adapterError];
}

- (void)onAdClicked
{
    [self.parentAdapter log: @"Rewarded ad click recorded for placement id: %@", self.placementId];
    [self.delegate didClickRewardedAd];
}

- (void)onUserRewardedWithReward:(AdjoeAdsReward *)reward
{
    [self.parentAdapter log: @"User earned reward for placement id: %@", self.placementId];
    self.grantedReward = YES;
}

- (void)onAdClosed
{
    if ( [self hasGrantedReward] || [self.parentAdapter shouldAlwaysRewardUser] )
    {
        MAReward *reward = [self.parentAdapter reward];
        [self.parentAdapter log: @"Rewarded user with reward: %@", reward];
        [self.delegate didRewardUserWithReward: reward];
    }
    
    [self.parentAdapter log: @"Rewarded ad hidden for placement id: %@", self.placementId];
    [self.delegate didHideRewardedAd];
}

@end

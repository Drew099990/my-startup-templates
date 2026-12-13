import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:purchases_ui_flutter/purchases_ui_flutter.dart';

class SubscriptionService extends ChangeNotifier {
  SubscriptionService._();

  static final SubscriptionService instance = SubscriptionService._();

  static const entitlementId = 'studipal_pro';
  static const lifetimeProductId = 'lifetime';
  static const yearlyProductId = 'yearly';
  static const monthlyProductId = 'monthly';

  static const _testApiKey = 'test_sCSUblwHfnsSadZcUPXFuygvhTN';
  static const _webSandboxApiKey = 'rcb_sb_dRXaAtmSvlQXCBboYDxetfZDB';
  static const _appleApiKey = String.fromEnvironment(
    'REVENUECAT_APPLE_API_KEY',
  );
  static const _googleApiKey = String.fromEnvironment(
    'REVENUECAT_GOOGLE_API_KEY',
  );
  static const _webApiKey = "rcb_sb_dRXaAtmSvlQXCBboYDxetfZDB";

  bool _isInitialized = false;
  bool _isLoading = false;
  bool _isPro = false;
  CustomerInfo? _customerInfo;
  Offerings? _offerings;
  String? _errorMessage;
  StreamSubscription<User?>? _authSubscription;
  CustomerInfoUpdateListener? _customerInfoListener;

  bool get isInitialized => _isInitialized;
  bool get isLoading => _isLoading;
  bool get isPro => _isPro;
  CustomerInfo? get customerInfo => _customerInfo;
  Offerings? get offerings => _offerings;
  Offering? get currentOffering => _offerings?.current;
  String? get errorMessage => _errorMessage;

  Future<void> initialize() async {
    if (_isInitialized) return;

    _setLoading(true);
    try {
      final apiKey = _resolveApiKey();

      if (kDebugMode) {
        await Purchases.setLogLevel(LogLevel.debug);
      }

      final configuration = PurchasesConfiguration(apiKey)
        ..appUserID = FirebaseAuth.instance.currentUser?.uid;
      await Purchases.configure(configuration);

      _customerInfoListener = _handleCustomerInfoUpdate;
      Purchases.addCustomerInfoUpdateListener(_customerInfoListener!);

      _authSubscription = FirebaseAuth.instance.authStateChanges().listen(
        _handleAuthStateChanged,
        onError: (Object error, StackTrace stackTrace) {
          _setError('Could not synchronize the signed-in user.', error);
        },
      );

      _isInitialized = true;
      await Future.wait([refreshCustomerInfo(), _loadOfferings()]);
    } catch (error, stackTrace) {
      _setError('RevenueCat could not be initialized.', error, stackTrace);
    } finally {
      _setLoading(false);
    }
  }

  String _resolveApiKey() {
    if (kIsWeb) {
      final key = kDebugMode ? _webSandboxApiKey : _webApiKey;
      if (!key.startsWith('rcb_')) {
        throw StateError(
          'A public RevenueCat Web Billing key is required for this build.',
        );
      }
      return key;
    }

    if (kDebugMode &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android)) {
      return _testApiKey;
    }

    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        if (!_appleApiKey.startsWith('appl_')) {
          throw StateError(
            'A public App Store RevenueCat key is required for this build.',
          );
        }
        return _appleApiKey;
      case TargetPlatform.android:
        if (!_googleApiKey.startsWith('goog_')) {
          throw StateError(
            'A public Google Play RevenueCat key is required for this build.',
          );
        }
        return _googleApiKey;
      default:
        throw UnsupportedError(
          'RevenueCat API keys are not configured for this platform.',
        );
    }
  }

  Future<void> refreshCustomerInfo() async {
    if (!_isInitialized) return;

    try {
      final customerInfo = await Purchases.getCustomerInfo();
      _handleCustomerInfoUpdate(customerInfo);
      _clearError();
    } catch (error, stackTrace) {
      _setError('Could not retrieve subscription status.', error, stackTrace);
    }
  }

  Future<void> restorePurchases() async {
    if (!_isInitialized) return;

    _setLoading(true);
    try {
      final customerInfo = await Purchases.restorePurchases();
      _handleCustomerInfoUpdate(customerInfo);
      _clearError();
    } on PlatformException catch (error) {
      if (_isPurchaseCancelled(error)) return;
      _setError('Purchases could not be restored.', error);
    } catch (error, stackTrace) {
      _setError('Purchases could not be restored.', error, stackTrace);
    } finally {
      _setLoading(false);
    }
  }

  Future<void> purchasePackage(Package package) async {
    if (!_isInitialized) return;

    _setLoading(true);
    try {
      final result = await Purchases.purchase(PurchaseParams.package(package));
      _handleCustomerInfoUpdate(result.customerInfo);
      _clearError();
    } on PlatformException catch (error) {
      if (_isPurchaseCancelled(error)) return;
      _setError('The purchase could not be completed.', error);
    } catch (error, stackTrace) {
      _setError('The purchase could not be completed.', error, stackTrace);
    } finally {
      _setLoading(false);
    }
  }

  Future<void> presentPaywall() async {
    if (!_isInitialized) return;
    if (!_supportsRevenueCatUi) {
      _setError(
        'Paywalls are available on iOS and Android.',
        UnsupportedError('RevenueCatUI is unavailable on this platform.'),
      );
      return;
    }

    _setLoading(true);
    try {
      final result = await RevenueCatUI.presentPaywallIfNeeded(entitlementId);
      if (result == PaywallResult.error) {
        throw StateError('The paywall failed to complete its operation.');
      }
      await refreshCustomerInfo();
    } on PlatformException catch (error) {
      if (_isPurchaseCancelled(error)) return;
      _setError('The paywall could not be displayed.', error);
    } catch (error, stackTrace) {
      _setError('The paywall could not be displayed.', error, stackTrace);
    } finally {
      _setLoading(false);
    }
  }

  Future<void> presentCustomerCenter() async {
    if (!_isInitialized) return;
    if (!_supportsRevenueCatUi) {
      _setError(
        'Customer Center is available on iOS and Android.',
        UnsupportedError('RevenueCatUI is unavailable on this platform.'),
      );
      return;
    }

    _setLoading(true);
    try {
      await RevenueCatUI.presentCustomerCenter(
        onRestoreCompleted: _handleCustomerInfoUpdate,
        onRestoreFailed: (error) {
          _setError('The restore could not be completed.', error);
        },
      );
      await refreshCustomerInfo();
    } on PlatformException catch (error) {
      _setError('Customer Center could not be displayed.', error);
    } catch (error, stackTrace) {
      _setError('Customer Center could not be displayed.', error, stackTrace);
    } finally {
      _setLoading(false);
    }
  }

  Package? packageForProduct(String productId) {
    final offering = currentOffering;
    if (offering == null) return null;

    switch (productId) {
      case monthlyProductId:
        return offering.monthly;
      case yearlyProductId:
        return offering.annual;
      case lifetimeProductId:
        return offering.lifetime;
    }

    final packages = offering.availablePackages;
    for (final package in packages) {
      if (package.storeProduct.identifier == productId) return package;
    }
    return null;
  }

  Future<void> _loadOfferings() async {
    try {
      _offerings = await Purchases.getOfferings();
      _clearError();
      notifyListeners();
    } catch (error, stackTrace) {
      _setError(
        'Subscription products could not be loaded.',
        error,
        stackTrace,
      );
    }
  }

  void _handleCustomerInfoUpdate(CustomerInfo customerInfo) {
    _customerInfo = customerInfo;
    _isPro = customerInfo.entitlements.all[entitlementId]?.isActive == true;
    notifyListeners();
  }

  Future<void> _handleAuthStateChanged(User? user) async {
    if (!_isInitialized) return;

    try {
      if (user != null) {
        final result = await Purchases.logIn(user.uid);
        _handleCustomerInfoUpdate(result.customerInfo);
      } else if (!await Purchases.isAnonymous) {
        final customerInfo = await Purchases.logOut();
        _handleCustomerInfoUpdate(customerInfo);
      }
      _clearError();
    } catch (error, stackTrace) {
      _setError('Could not synchronize the signed-in user.', error, stackTrace);
    }
  }

  bool get _supportsRevenueCatUi =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool _isPurchaseCancelled(PlatformException error) =>
      PurchasesErrorHelper.getErrorCode(error) ==
      PurchasesErrorCode.purchaseCancelledError;

  void _setLoading(bool value) {
    if (_isLoading == value) return;
    _isLoading = value;
    notifyListeners();
  }

  void _setError(String message, Object error, [StackTrace? stackTrace]) {
    _errorMessage = message;
    debugPrint('SubscriptionService: $message');
    debugPrint('$error');
    if (stackTrace != null) {
      debugPrintStack(stackTrace: stackTrace);
    }
    notifyListeners();
  }

  void _clearError() {
    if (_errorMessage == null) return;
    _errorMessage = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    if (_customerInfoListener != null) {
      Purchases.removeCustomerInfoUpdateListener(_customerInfoListener!);
    }
    super.dispose();
  }
}

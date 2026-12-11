import 'package:bookserver/data/device_name.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MacOsDeviceInfo mac(String computerName) =>
      MacOsDeviceInfo.setMockInitialValues(
        computerName: computerName,
        hostName: 'alices-macbook.local',
        arch: 'arm64',
        model: 'Mac15,6',
        modelName: 'MacBook Pro',
        kernelVersion: 'Darwin',
        osRelease: '25.5.0',
        majorVersion: 26,
        minorVersion: 5,
        patchVersion: 0,
        activeCPUs: 8,
        memorySize: 0,
        cpuFrequency: 0,
        systemGUID: 'guid',
      );

  IosDeviceInfo iPhone(String name) => IosDeviceInfo.setMockInitialValues(
    name: name,
    systemName: 'iOS',
    systemVersion: '26.0',
    model: 'iPhone',
    modelName: 'iPhone 17',
    localizedModel: 'iPhone',
    freeDiskSize: 0,
    totalDiskSize: 0,
    isPhysicalDevice: true,
    isiOSAppOnMac: false,
    isiOSAppOnVision: false,
    physicalRamSize: 0,
    availableRamSize: 0,
    utsname: IosUtsname.setMockInitialValues(
      sysname: 'Darwin',
      nodename: 'iPhone',
      release: '25.0.0',
      version: 'Darwin',
      machine: 'iPhone18,1',
    ),
  );

  AndroidDeviceInfo android(String name) =>
      AndroidDeviceInfo.setMockInitialValues(
        version: AndroidBuildVersion.setMockInitialValues(
          codename: 'REL',
          incremental: '1',
          previewSdkInt: 0,
          release: '16',
          sdkInt: 36,
          securityPatch: null,
          baseOS: null,
        ),
        board: 'board',
        bootloader: 'boot',
        brand: 'google',
        device: 'frankel',
        display: 'display',
        fingerprint: 'fingerprint',
        hardware: 'hardware',
        host: 'host',
        id: 'id',
        manufacturer: 'Google',
        model: 'Pixel 10 Pro',
        product: 'frankel',
        name: name,
        supported32BitAbis: const [],
        supported64BitAbis: const [],
        supportedAbis: const [],
        tags: 'release-keys',
        time: 0,
        type: 'user',
        isPhysicalDevice: true,
        freeDiskSize: 0,
        totalDiskSize: 0,
        systemFeatures: const [],
        isLowRamDevice: false,
        physicalRamSize: 0,
        availableRamSize: 0,
      );

  WebBrowserInfo browser(String userAgent, {String vendor = ''}) =>
      WebBrowserInfo(
        appCodeName: 'Mozilla',
        appName: 'Netscape',
        appVersion: '5.0',
        deviceMemory: null,
        language: 'en',
        languages: const ['en'],
        platform: 'MacIntel',
        product: 'Gecko',
        productSub: '20030107',
        userAgent: userAgent,
        vendor: vendor,
        vendorSub: '',
        maxTouchPoints: 0,
        hardwareConcurrency: 8,
      );

  test("a Mac or a PC goes by the computer's name", () {
    expect(deviceNameOf(mac("Alice's MacBook Pro")), "Alice's MacBook Pro");
  });

  test('an iPhone goes by what iOS answers, the bare model without the entitlement', () {
    expect(deviceNameOf(iPhone('iPhone')), 'iPhone');
  });

  test("an Android phone goes by the name in its settings, else by its maker and model", () {
    expect(deviceNameOf(android("Alice's Pixel")), "Alice's Pixel");
    expect(deviceNameOf(android(' ')), 'Google Pixel 10 Pro');
  });

  test('the web page goes by its browser, and an unknown one by none', () {
    expect(
      deviceNameOf(
        browser(
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:140.0) Gecko/20100101 Firefox/140.0',
        ),
      ),
      'Firefox',
    );
    expect(deviceNameOf(browser('SomethingNew/1.0')), isNull);
  });
}

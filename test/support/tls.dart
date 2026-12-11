import 'dart:io';

/// Certificates from an authority made for one test run: a server's for `localhost`, and another
/// device's for `other.example.test`.
class TestCertificates {
  TestCertificates._(this._directory);

  final Directory _directory;

  /// Makes them with `openssl`, which must be on the PATH.
  // macOS refuses a server certificate valid for more than 825 days, even from an authority the
  // app trusts, so certificates kept in the repository would stop working.
  static Future<TestCertificates> make() async {
    final directory = await Directory.systemTemp.createTemp('bookserver-tls');
    Future<void> openssl(List<String> arguments) async {
      final result = await Process.run(
        'openssl',
        arguments,
        workingDirectory: directory.path,
      );
      if (result.exitCode != 0) {
        throw StateError('openssl ${arguments.first} failed: ${result.stderr}');
      }
    }

    await File('${directory.path}/authority.cnf').writeAsString('''
[req]
distinguished_name = name
x509_extensions = authority
prompt = no
[name]
CN = Bookserver test authority
[authority]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
''');
    await openssl([
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-sha256',
      '-days',
      '2',
      '-config',
      'authority.cnf',
      '-keyout',
      'authority.key',
      '-out',
      'authority.pem',
    ]);
    var serial = 1;
    for (final name in ['localhost', 'other.example.test']) {
      await File('${directory.path}/$name.ext').writeAsString('''
subjectAltName = DNS:$name
basicConstraints = CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
''');
      await openssl([
        'req',
        '-new',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-subj',
        '/CN=$name',
        '-keyout',
        '$name.key',
        '-out',
        '$name.csr',
      ]);
      await openssl([
        'x509',
        '-req',
        '-in',
        '$name.csr',
        '-CA',
        'authority.pem',
        '-CAkey',
        'authority.key',
        '-set_serial',
        '${serial++}',
        '-days',
        '2',
        '-sha256',
        '-extfile',
        '$name.ext',
        '-out',
        '$name.pem',
      ]);
    }
    return TestCertificates._(directory);
  }

  /// Trusts only the test authority.
  SecurityContext trusting() =>
      SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificates('${_directory.path}/authority.pem');

  /// A server's certificate for `localhost`.
  SecurityContext localhostServer() => _server('localhost');

  /// A server's certificate for `other.example.test`: another device.
  SecurityContext otherServer() => _server('other.example.test');

  SecurityContext _server(String name) => SecurityContext()
    ..useCertificateChain('${_directory.path}/$name.pem')
    ..usePrivateKey('${_directory.path}/$name.key');

  Future<void> delete() => _directory.delete(recursive: true);
}

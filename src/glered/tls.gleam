//// TLS settings, to be used with `config.tls`.
////
//// The certificate of the server is always verified, unless
//// `without_verification` is used.

import gleam/dynamic.{type Dynamic}
import gleam/option.{type Option, None, Some}

pub opaque type Tls {
  // `glered_ffi:tls_options/1` depends on the shape of this record.
  Tls(
    verification: Verification,
    server_name: Option(String),
    options: List(Dynamic),
  )
}

type Verification {
  SystemCertificates
  CaCertificateFile(String)
  NoVerification
}

type ClientOption {
  Certfile(String)
  Keyfile(String)
  Password(String)
}

/// Verify the server using the certificate authorities trusted by the operating
/// system.
pub fn new() -> Tls {
  Tls(verification: SystemCertificates, server_name: None, options: [])
}

/// Verify the server using the certificate authorities in a PEM file, instead of
/// the ones trusted by the operating system.
pub fn ca_certificate_file(tls: Tls, path: String) -> Tls {
  Tls(..tls, verification: CaCertificateFile(path))
}

/// Accept any certificate. This makes the connection vulnerable to
/// man-in-the-middle attacks, so it should only be used in development.
pub fn without_verification(tls: Tls) -> Tls {
  Tls(..tls, verification: NoVerification)
}

/// Authenticate the client using a certificate and private key in PEM files.
pub fn client_certificate(
  tls: Tls,
  certificate_file certificate_file: String,
  key_file key_file: String,
) -> Tls {
  tls
  |> prepend(to_dynamic(Certfile(certificate_file)))
  |> prepend(to_dynamic(Keyfile(key_file)))
}

/// The password of the private key given to `client_certificate`.
pub fn key_password(tls: Tls, password: String) -> Tls {
  prepend(tls, to_dynamic(Password(password)))
}

/// The host name to send to the server and to verify its certificate against.
/// The default is the host of the address connected to.
///
/// This is useful for clusters, as their nodes are often known by IP address
/// only.
pub fn server_name(tls: Tls, name: String) -> Tls {
  Tls(..tls, server_name: Some(name))
}

/// Add any other [`ssl:tls_client_option()`][1]. It takes precedence over
/// options set by the other functions.
///
/// [1]: https://www.erlang.org/doc/apps/ssl/ssl.html#t:tls_client_option/0
pub fn option(tls: Tls, option: Dynamic) -> Tls {
  prepend(tls, option)
}

fn prepend(tls: Tls, option: Dynamic) -> Tls {
  Tls(..tls, options: [option, ..tls.options])
}

@external(erlang, "glered_ffi", "tls_file_option")
fn to_dynamic(option: ClientOption) -> Dynamic

//! LAN discovery: advertise Shelf over mDNS (`_shelf._tcp`).
//!
//! Base URL comes from `SHELF_ADVERTISE_URL` when set; otherwise from a concrete
//! listen address, otherwise from the host's primary non-loopback IPv4. When none
//! of those are knowable, advertising is skipped (operator sets the env var).

use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};

/// Resolved advertise target for mDNS + TXT `url`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AdvertiseTarget {
    pub base_url: String,
    pub host_ip: IpAddr,
    pub port: u16,
}

const OPDS_PATH: &str = "/api/v1/opds";
const SERVICE_TYPE: &str = "_shelf._tcp.local.";
const INSTANCE: &str = "Shelf";
const HOSTNAME: &str = "shelf.local.";

/// Resolve what clients should open. `advertise_url` is `SHELF_ADVERTISE_URL` when set.
pub fn resolve_advertise_target(
    listen: SocketAddr,
    advertise_url: Option<&str>,
) -> Result<AdvertiseTarget, String> {
    if let Some(raw) = advertise_url.map(str::trim).filter(|s| !s.is_empty()) {
        return parse_advertise_url(raw, listen.port());
    }

    let port = listen.port();
    match listen.ip() {
        IpAddr::V4(ip) if !ip.is_unspecified() && !ip.is_loopback() => {
            return Ok(AdvertiseTarget {
                base_url: format!("http://{ip}:{port}"),
                host_ip: IpAddr::V4(ip),
                port,
            });
        }
        IpAddr::V6(ip) if !ip.is_unspecified() && !ip.is_loopback() => {
            return Ok(AdvertiseTarget {
                base_url: format!("http://[{ip}]:{port}"),
                host_ip: IpAddr::V6(ip),
                port,
            });
        }
        _ => {}
    }

    if let Some(ip) = primary_ipv4() {
        return Ok(AdvertiseTarget {
            base_url: format!("http://{ip}:{port}"),
            host_ip: IpAddr::V4(ip),
            port,
        });
    }

    Err(
        "cannot determine LAN address for mDNS (listen is unspecified/loopback). \
         Set SHELF_ADVERTISE_URL=http://<lan-ip>:<port>"
            .into(),
    )
}

fn parse_advertise_url(raw: &str, fallback_port: u16) -> Result<AdvertiseTarget, String> {
    let without_scheme = raw
        .strip_prefix("https://")
        .or_else(|| raw.strip_prefix("http://"))
        .ok_or_else(|| {
            format!("SHELF_ADVERTISE_URL must start with http:// or https:// (got {raw:?})")
        })?;
    let scheme = if raw.starts_with("https://") {
        "https"
    } else {
        "http"
    };
    let authority = without_scheme
        .split('/')
        .next()
        .unwrap_or(without_scheme)
        .trim();
    if authority.is_empty() {
        return Err("SHELF_ADVERTISE_URL missing host".into());
    }

    let (host, port) = if let Some(rest) = authority.strip_prefix('[') {
        let (host, after) = rest
            .split_once(']')
            .ok_or_else(|| "SHELF_ADVERTISE_URL has invalid IPv6 brackets".to_string())?;
        let port = if let Some(p) = after.strip_prefix(':') {
            p.parse::<u16>()
                .map_err(|_| format!("SHELF_ADVERTISE_URL bad port: {p}"))?
        } else if after.is_empty() {
            fallback_port
        } else {
            return Err("SHELF_ADVERTISE_URL has junk after IPv6 host".into());
        };
        (host.to_string(), port)
    } else if let Some((host, p)) = authority.rsplit_once(':') {
        if host.contains(':') {
            // bare IPv6 without brackets — reject
            return Err("SHELF_ADVERTISE_URL IPv6 host must be in [brackets]".into());
        }
        let port = p
            .parse::<u16>()
            .map_err(|_| format!("SHELF_ADVERTISE_URL bad port: {p}"))?;
        (host.to_string(), port)
    } else {
        (authority.to_string(), fallback_port)
    };

    let host_ip: IpAddr = host.parse().map_err(|_| {
        format!(
            "SHELF_ADVERTISE_URL host must be an IP address for mDNS A/AAAA records (got {host:?})"
        )
    })?;

    let base_url = match host_ip {
        IpAddr::V4(ip) => format!("{scheme}://{ip}:{port}"),
        IpAddr::V6(ip) => format!("{scheme}://[{ip}]:{port}"),
    };
    Ok(AdvertiseTarget {
        base_url,
        host_ip,
        port,
    })
}

/// Best-effort primary IPv4 (UDP connect trick; no packets sent).
fn primary_ipv4() -> Option<Ipv4Addr> {
    let socket = UdpSocket::bind("0.0.0.0:0").ok()?;
    socket.connect("8.8.8.8:80").ok()?;
    match socket.local_addr().ok()?.ip() {
        IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_unspecified() => Some(ip),
        _ => None,
    }
}

/// Start mDNS responder. Returns a keep-alive handle; drop/shutdown stops advertising.
pub fn start(listen: SocketAddr) -> Result<mdns_sd::ServiceDaemon, String> {
    if std::env::var("SHELF_MDNS")
        .map(|v| v == "0" || v.eq_ignore_ascii_case("false"))
        .unwrap_or(false)
    {
        return Err("mDNS disabled via SHELF_MDNS=0".into());
    }

    let advertise_url = std::env::var("SHELF_ADVERTISE_URL").ok();
    let target = resolve_advertise_target(listen, advertise_url.as_deref())?;

    let daemon = mdns_sd::ServiceDaemon::new().map_err(|e| format!("mDNS daemon: {e}"))?;
    let props = [("path", OPDS_PATH), ("url", target.base_url.as_str())];
    let service = mdns_sd::ServiceInfo::new(
        SERVICE_TYPE,
        INSTANCE,
        HOSTNAME,
        target.host_ip,
        target.port,
        &props[..],
    )
    .map_err(|e| format!("mDNS service info: {e}"))?;

    daemon
        .register(service)
        .map_err(|e| format!("mDNS register: {e}"))?;

    println!(
        "Shelf mDNS advertising {} on {} (OPDS {})",
        SERVICE_TYPE.trim_end_matches('.'),
        target.base_url,
        OPDS_PATH
    );
    Ok(daemon)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{Ipv4Addr, SocketAddrV4};

    #[test]
    fn env_url_wins_over_listen() {
        let listen = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::new(10, 0, 0, 5), 8080));
        let t = resolve_advertise_target(listen, Some("http://192.168.1.20:9090")).unwrap();
        assert_eq!(t.base_url, "http://192.168.1.20:9090");
        assert_eq!(t.port, 9090);
        assert_eq!(t.host_ip, IpAddr::V4(Ipv4Addr::new(192, 168, 1, 20)));
    }

    #[test]
    fn concrete_listen_used_when_no_env() {
        let listen = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::new(10, 0, 0, 5), 8080));
        let t = resolve_advertise_target(listen, None).unwrap();
        assert_eq!(t.base_url, "http://10.0.0.5:8080");
        assert_eq!(t.port, 8080);
    }

    #[test]
    fn loopback_listen_without_env_needs_primary_or_errors() {
        let listen = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::LOCALHOST, 8080));
        // May succeed if the host has a LAN IP; if so, URL must not be loopback.
        match resolve_advertise_target(listen, None) {
            Ok(t) => assert!(!t.host_ip.is_loopback()),
            Err(msg) => assert!(msg.contains("SHELF_ADVERTISE_URL")),
        }
    }

    #[test]
    fn rejects_non_http_scheme() {
        let listen = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::LOCALHOST, 8080));
        let err = resolve_advertise_target(listen, Some("ftp://192.168.1.1:8080")).unwrap_err();
        assert!(err.contains("http://"));
    }

    #[test]
    fn rejects_hostname_without_ip() {
        let listen = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::LOCALHOST, 8080));
        let err = resolve_advertise_target(listen, Some("http://shelf.example:8080")).unwrap_err();
        assert!(err.contains("IP address"));
    }

    #[test]
    fn https_env_preserved_in_base_url() {
        let listen = SocketAddr::V4(SocketAddrV4::new(Ipv4Addr::LOCALHOST, 8080));
        let t = resolve_advertise_target(listen, Some("https://192.168.1.9")).unwrap();
        assert_eq!(t.base_url, "https://192.168.1.9:8080");
        assert_eq!(t.port, 8080);
    }
}

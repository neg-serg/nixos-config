# AdGuardHome data for hosts/trantor/services/policy.nix: the LAN rewrites and
# the curated upstream filter lists. Data, not policy — the lists are URLs
# with an on/off flag, and keeping them out of the module body is what makes
# the module readable.
let
  # Positional constructor for adguardhome.filterLists below: nixfmt keeps a
  # four-name `inherit` on one line, so each record costs one line.
  #
  # The id is fixed, never generated. AdGuardHome keys its on-disk filter cache
  # by this number, so a changing id means a cold cache on every restart: every
  # list is re-downloaded, and if one of them is unreachable at that moment the
  # filter engine ends up with zero rules and blocking silently stops. Registry
  # lists keep their HostlistsRegistry number (filter_N.txt → N); everything
  # else sits at 1000+ so the mapping stays unambiguous.
  adguardFilter = id: name: url: enabled: {
    inherit
      id
      name
      url
      enabled
      ;
  };
in
{
  rewrites = [
    {
      domain = "trantor";
      answer = "192.168.0.10";
    }
    {
      domain = "trantor.local";
      answer = "192.168.0.10";
    }
    # Instagram is blocked at IP level on this network: a raw TCP SYN to the
    # address its DNS returns times out before any TLS, so the TLS/QUIC desync
    # in zapret2 has nothing to rewrite. The service itself is up — another
    # edge address (verified below) serves the name with a valid certificate —
    # so pin the two names that resolve to the blackholed address. The API and
    # the CDNs already resolve to reachable addresses and are left alone.
    # This rots when Facebook rotates the edge or the blocked list catches up;
    # re-check with:
    #   for ip in $(dig +short www.instagram.com A); do
    #     timeout 3 bash -c "exec 3<>/dev/tcp/$ip/443" && echo "$ip open"; done
    # and swap the answer for an address that opens.
    {
      domain = "instagram.com";
      answer = "157.240.241.174";
    }
    {
      domain = "www.instagram.com";
      answer = "157.240.241.174";
    }
  ];
  filterLists = [
    # Core/general
    (adguardFilter 1 "AdGuard DNS filter"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt"
      true
    )
    # big.oisd.nl is unreachable from this network (direct connect times out;
    # only the sing-box proxy gets through, and AdGuardHome ignores proxy
    # environment variables). This is the same OISD big list published as
    # domains, from a GitHub raw URL that answers directly.
    (adguardFilter 1001 "OISD full"
      "https://raw.githubusercontent.com/sjhgvr/oisd/main/domainswild2_big.txt"
      true
    )
    (adguardFilter 1002 "AdAway"
      "https://raw.githubusercontent.com/AdAway/adaway.github.io/master/hosts.txt"
      false
    )

    # Well-known hostlists (mostly covered by OISD, kept optional)
    (adguardFilter 3 "Peter Lowe's Blocklist"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_3.txt"
      false
    )
    (adguardFilter 4 "Dan Pollock's Hosts"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_4.txt"
      false
    )
    (adguardFilter 33 "Steven Black's List"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_33.txt"
      false
    )

    # Security-focused
    (adguardFilter 12 "Dandelion Sprout Anti‑Malware"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_12.txt"
      true
    )
    (adguardFilter 18 "Phishing Army"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_18.txt"
      true
    )
    (adguardFilter 11 "URLHaus Malicious URL"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_11.txt"
      true
    )
    (adguardFilter 10 "Scam Blocklist (DurableNapkin)"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_10.txt"
      true
    )

    # Niche/optional
    (adguardFilter 8 "NoCoin (Cryptomining)"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_8.txt"
      false
    )
    (adguardFilter 7 "Smart‑TV Blocklist"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_7.txt"
      false
    )
    (adguardFilter 6 "Game Console Adblock"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_6.txt"
      false
    )
    (adguardFilter 24 "1Hosts Lite"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_24.txt"
      false
    )
    (adguardFilter 70 "1Hosts Xtra"
      "https://adguardteam.github.io/HostlistsRegistry/assets/filter_70.txt"
      false
    )

    # Regional (RU) — Adblock syntax lists; optional at DNS level
    (adguardFilter 1003 "AdGuard Russian filter"
      "https://filters.adtidy.org/extension/ublock/filters/2.txt"
      true
    )
    # Off: the download dies mid-read on this network often enough that the
    # whole update pass ends in a timeout, which is exactly what leaves the
    # filter engine empty after a restart. AdGuard Russian filter above already
    # covers RU ad hosts, which is all DNS-level filtering can do here anyway.
    (adguardFilter 1004 "RU AdList + EasyList"
      "https://easylist-downloads.adblockplus.org/ruadlist+easylist.txt"
      false
    )
  ];
}

# Google's Maven repository, which the Android Gradle plugin and the AndroidX
# libraries resolve from, including the AndroidX artifacts that Compose for
# desktop needs. Gradle's google() points at dl.google.com, which also serves
# the Android SDK packages that sdkmanager downloads. Google answers each DNS
# lookup from a different address, so its hosts cannot be listed as domains.
# Google's published IPv4 ranges are fetched instead each time the firewall
# applies its rules, and a failed fetch stops the firewall before it changes
# anything. The list is fetched once even when more than one stack asks for it,
# and the firewall drops the ranges it is given twice.
GOOGLE_IP_RANGES_JSON="${GOOGLE_IP_RANGES_JSON:-$(curl -fsS --max-time 20 https://www.gstatic.com/ipranges/goog.json)}"
FIREWALL_ADDRESS_RANGES+=($(jq -r '.prefixes[].ipv4Prefix // empty' <<<"$GOOGLE_IP_RANGES_JSON"))

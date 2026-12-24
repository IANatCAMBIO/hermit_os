# =============================================================================
# cert.mk — `make cert`: a self-signed code-signing certificate named
# $(SIGN_AS) in the login keychain, for an app whose signature must stay the
# same from one build to the next without an Apple certificate.  Included
# after app.mk, which signs with it from then on.
#
# Run once.  macOS asks for the login password, to trust the certificate for
# code signing; the first signing may ask to use the keychain ("Always
# Allow").
# =============================================================================

.PHONY: cert
cert:
	@if security find-identity -v -p codesigning 2>/dev/null | grep -q '"$(SIGN_AS)"'; then \
		echo "Certificate '$(SIGN_AS)' already exists — nothing to do."; \
	else \
		echo "Creating local code-signing certificate '$(SIGN_AS)'..."; \
		T=$$(mktemp -d); trap 'rm -rf "$$T"' EXIT; set -e; \
		printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=$(SIGN_AS)\n[ext]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > $$T/cfg; \
		openssl req -new -x509 -newkey rsa:2048 -nodes \
			-keyout $$T/key.pem -out $$T/cert.pem \
			-days 3650 -config $$T/cfg 2>/dev/null; \
		openssl pkcs12 -export \
			-inkey $$T/key.pem -in $$T/cert.pem \
			-out $$T/cert.p12 -passout pass:hermit \
			-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 2>/dev/null; \
		security import $$T/cert.p12 \
			-k ~/Library/Keychains/login.keychain-db \
			-P 'hermit' -T /usr/bin/codesign; \
		security add-trusted-cert -r trustRoot -p codeSign \
			-k ~/Library/Keychains/login.keychain-db $$T/cert.pem; \
		echo "Done. Rebuild the app to use it."; \
	fi

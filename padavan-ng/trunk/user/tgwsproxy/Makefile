all:
	@test -s tgwsproxy || { echo "TG WS Proxy binary missing; run pre-build.sh first."; exit 1; }
	@chmod 0755 tgwsproxy

romfs:
	$(ROMFSINST) -p +x tgwsproxy /usr/sbin/tgwsproxy

clean:
	@true

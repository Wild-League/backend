FROM openresty/openresty:alpine-fat

WORKDIR /app

RUN apk add --no-cache openssl-dev ca-certificates \
	&& luarocks install lapis 1.16.0-1

RUN luarocks install lua-resty-jwt 0.2.3-0

RUN luarocks install luaossl 20260910-0 \
	&& luarocks install luasec 1.3.2-1

COPY app.lua config.lua nginx.conf mime.types ./
COPY db ./db
COPY scripts ./scripts
COPY lib ./lib
COPY src/prefix_routes.lua src/prefix_routes.lua
COPY src/api/api.lua src/api/api.lua
COPY src/api/auth.lua src/api/auth.lua
COPY src/api/user.lua src/api/user.lua
COPY src/api/card.lua src/api/card.lua
COPY src/api/deck.lua src/api/deck.lua
COPY src/api/waitlist.lua src/api/waitlist.lua
COPY src/api/admin_site.lua src/api/admin_site.lua
COPY src/api/inbox.lua src/api/inbox.lua
COPY src/api/nodeinfo.lua src/api/nodeinfo.lua
COPY src/serializers src/serializers
COPY src/services src/services
COPY src/well_known src/well_known
COPY docker/lapis/entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh \
	&& mkdir -p logs

EXPOSE 8000

ENTRYPOINT ["/entrypoint.sh"]

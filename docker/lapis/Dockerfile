FROM openresty/openresty:alpine-fat

WORKDIR /app

RUN apk add --no-cache openssl-dev \
	&& luarocks install lapis 1.16.0-1

RUN luarocks install lua-resty-jwt 0.2.3-0

COPY app.lua config.lua nginx.conf mime.types ./
COPY db ./db
COPY src/prefix_routes.lua src/prefix_routes.lua
COPY src/api/api.lua src/api/api.lua
COPY src/api/auth.lua src/api/auth.lua
COPY src/api/user.lua src/api/user.lua
COPY src/api/card.lua src/api/card.lua
COPY src/api/deck.lua src/api/deck.lua
COPY src/serializers src/serializers
COPY src/services src/services
COPY src/well_known src/well_known
COPY docker/lapis/entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh \
	&& mkdir -p logs

EXPOSE 9090

ENTRYPOINT ["/entrypoint.sh"]

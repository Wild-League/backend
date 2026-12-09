FROM openresty/openresty:alpine-fat

WORKDIR /app

RUN apk add --no-cache openssl-dev \
	&& luarocks install lapis 1.16.0-1

COPY app.lua config.lua nginx.conf mime.types ./
COPY db ./db
COPY src/prefix_routes.lua src/prefix_routes.lua
COPY src/api/api.lua src/api/api.lua
COPY src/well_known src/well_known
COPY docker/lapis/entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh \
	&& mkdir -p logs

EXPOSE 9090

ENTRYPOINT ["/entrypoint.sh"]

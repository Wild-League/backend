local config = require("lapis.config")

local function env(name, fallback)
	local value = os.getenv(name)
	if value == nil or value == "" then
		return fallback
	end
	return value
end

local function rstrip_slash(value)
	return (value:gsub("/+$", ""))
end

local function postgres_config()
	return {
		host = env("POSTGRES_HOST", "localhost"),
		port = tonumber(env("POSTGRES_PORT", "5432")),
		user = env("POSTGRES_USER", "postgres"),
		password = os.getenv("POSTGRES_PASSWORD") or "",
		database = env("POSTGRES_DB", "wildleague"),
	}
end

local function app_config(code_cache)
	local api_url = rstrip_slash(env("API_URL", "http://localhost:8000"))
	local url = rstrip_slash(env("URL", api_url))

	return {
		server = "nginx",
		code_cache = code_cache,
		num_workers = 1,
		port = tonumber(env("PORT", "9090")),
		secret = os.getenv("SECRET_KEY"),
		postgres = postgres_config(),
		url = url,
		api_url = api_url,
		public_url = rstrip_slash(env("PUBLIC_URL", url)),
		domain = env("DOMAIN", "@wildleague.org"),
		nakama_url = rstrip_slash(env("NAKAMA_URL", "http://localhost:7350")),
		nakama_http_key = env("NAKAMA_HTTP_KEY", "defaulthttpkey"),
		postmark_token = os.getenv("POSTMARK_TOKEN"),
		seaweed = {
			s3_endpoint = env("SEAWEED_S3_ENDPOINT", "localhost:8333"),
			access_key = env("SEAWEED_ACCESS_KEY", ""),
			secret_key = env("SEAWEED_SECRET_KEY", ""),
			card_bucket = env("SEAWEED_CARD_BUCKET", "cards"),
			public_base_url = env("SEAWEED_PUBLIC_BASE_URL", ""),
		},
	}
end

config("development", app_config("off"))
config("production", app_config("on"))

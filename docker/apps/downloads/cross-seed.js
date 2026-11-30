// cross-seed v6 options: https://www.cross-seed.org/docs/basics/options
// The docs warn against dropping options, so every one is listed.
const { PROWLARR_API_KEY, SONARR_API_KEY, RADARR_API_KEY } = process.env;

// Prowlarr indexer IDs (1 TorrentLeech, 2 MyAnonamouse, 3 DigitalCore). A
// tracker added to Prowlarr is only searched once its ID is listed here.
const indexers = [1, 2, 3];

module.exports = {
	// Generated on first start and kept in the database; `docker compose exec
	// cross-seed cross-seed api-key` prints it.
	apiKey: undefined,
	torznab: indexers.map(
		(id) => `http://prowlarr:9696/${id}/api?apikey=${PROWLARR_API_KEY}`,
	),
	sonarr: [`http://sonarr:8989/?apikey=${SONARR_API_KEY}`],
	radarr: [`http://radarr:7878/?apikey=${RADARR_API_KEY}`],
	host: "0.0.0.0",
	port: 2468,
	notificationWebhookUrls: [],
	// qBittorrent skips WebUI auth for its whitelisted subnets, which cover the
	// proxy network, so the URL carries no credentials.
	torrentClients: ["qbittorrent:http://qbittorrent:8080"],
	useClientTorrents: true,
	delay: 30,
	dataDirs: [],
	linkCategory: "cross-seed-link",
	// On the same NFS share as qbittorrent's downloads, or hardlinks fail.
	linkDirs: ["/media/downloads/cross-seed"],
	linkType: "hardlink",
	flatLinking: false,
	matchMode: "flexible",
	skipRecheck: true,
	autoResumeMaxDownload: 52428800,
	ignoreNonRelevantFilesToResume: false,
	maxDataDepth: 2,
	torrentDir: null,
	outputDir: null,
	includeSingleEpisodes: false,
	// MyAnonamouse carries only books and audiobooks, which the default
	// (mostly-video torrents only) would never search.
	includeNonVideos: true,
	seasonFromEpisodes: 1,
	fuzzySizeThreshold: 0.02,
	excludeOlder: "2 weeks",
	excludeRecentSearch: "3 days",
	action: "inject",
	duplicateCategories: false,
	rssCadence: "30 minutes",
	searchCadence: "1 day",
	snatchTimeout: "30 seconds",
	searchTimeout: "2 minutes",
	searchLimit: 400,
	blockList: [],
};

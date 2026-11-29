// Exterior door positions from the installed city maps (ENEX). Keys survive admin moves and deletions.
enum E_CITY_PROPERTY { cpKey[20], cpName[32], cpType, cpPrice, Float:cpX, Float:cpY, Float:cpZ }
static const gCityProperties[][E_CITY_PROPERTY] =
{
	{ "LS-h1", "", 1, 35000, 315.684, -1769.810, 4.629 },
	{ "LS-h2", "", 1, 35000, 893.617, -1636.300, 14.987 },
	{ "LS-h3", "", 5, 75000, 1331.940, -633.096, 109.245 },
	{ "LS-h4", "", 1, 35000, 1684.740, -2099.000, 13.851 },
	{ "LS-h5", "", 1, 35000, 2111.230, -1279.710, 25.955 },
	{ "LS-h6", "", 1, 35000, 2483.380, -1996.190, 13.851 },
	{ "LS-FDBURG", "Burger Shot LS", 8, 42000, 811.982, -1616.020, 13.618 },
	{ "LS-FDCHICK", "Cluckin Bell LS", 8, 42000, 2419.950, -1509.800, 24.157 },
	{ "LS-FDPIZA", "Pizza Stack LS", 8, 40000, 2105.320, -1806.490, 13.694 },
	{ "LS-CLOTHGP", "Binco LS", 3, 35000, 1456.770, -1138.020, 24.287 },
	{ "LS-BAR1", "City Bar LS", 2, 30000, 1836.900, -1681.750, 13.364 },
	{ "LS-AMMUN1", "Ammu-Nation LS", 4, 80000, 1368.350, -1279.060, 13.550 },
	{ "LS-X7_11S", "24/7 LS", 1, 40000, 1352.310, -1758.300, 13.515 },
	{ "SF-h1", "", 1, 35000, -2700.320, 820.308, 49.999 },
	{ "SF-h2", "", 1, 35000, -2454.440, -135.879, 26.222 },
	{ "SF-h3", "", 1, 35000, -2425.940, 337.870, 36.997 },
	{ "SF-h4", "", 1, 35000, -2213.540, 720.845, 49.426 },
	{ "SF-h5", "", 5, 75000, -2099.680, 897.485, 76.966 },
	{ "SF-h6", "", 5, 75000, -2027.730, -40.549, 38.826 },
	{ "SF-FDBURG", "Burger Shot SF", 8, 42000, -1912.270, 828.025, 35.562 },
	{ "SF-FDCHICK", "Cluckin Bell SF", 8, 42000, -1815.840, 618.678, 35.299 },
	{ "SF-FDPIZA", "Pizza Stack SF", 8, 40000, -1808.690, 945.863, 24.865 },
	{ "SF-CLOTHGP", "Binco SF", 3, 35000, -1883.200, 865.473, 35.260 },
	{ "SF-BAR1", "City Bar SF", 2, 30000, -2551.790, 193.778, 6.219 },
	{ "SF-AMMUN1", "Ammu-Nation SF", 4, 80000, -2625.850, 208.345, 4.989 },
	{ "LV-h1", "", 1, 35000, 929.122, 2006.430, 11.478 },
	{ "LV-h2", "", 1, 35000, 1274.280, 2522.470, 10.993 },
	{ "LV-h3", "", 1, 35000, 1408.050, 1897.080, 11.587 },
	{ "LV-h4", "", 4, 48000, 1965.110, 1622.540, 12.879 },
	{ "LV-h5", "", 4, 48000, 2226.030, 1837.920, 10.964 },
	{ "LV-h6", "", 4, 48000, 2238.990, 1285.050, 10.825 },
	{ "LV-FDBURG", "Burger Shot LV", 8, 42000, 2366.740, 2071.020, 10.822 },
	{ "LV-FDCHICK", "Cluckin Bell LV", 8, 42000, 2638.580, 1671.180, 11.023 },
	{ "LV-FDPIZA", "Pizza Stack LV", 8, 40000, 2638.580, 1849.970, 11.023 },
	{ "LV-CLOTHGP", "Binco LV", 3, 35000, 2572.070, 1904.830, 11.023 },
	{ "LV-BAR1", "City Bar LV", 2, 30000, 2507.440, 1242.310, 10.833 },
	{ "LV-X7_11S", "24/7 LV", 1, 40000, 2247.660, 2396.260, 10.822 }
};

static bool:CityProperty_Exec(const query[])
{
	new DBResult:r = DB_ExecuteQuery(gDB, "%s", query);
	if (r == DBResult:0) return false;
	DB_FreeResultSet(r);
	return true;
}

stock CityProperties_Load(bool:houses)
{
	if (!CityProperty_Exec("CREATE TABLE IF NOT EXISTS city_property_seeds (seed TEXT PRIMARY KEY)")) return;
	if (!CityProperty_Exec("BEGIN IMMEDIATE")) return;
	new query[768], tableName[16], limit = houses ? MAX_HOUSES : MAX_BUSINESSES;
	if (houses) strcat(tableName, "houses");
	else strcat(tableName, "businesses");
	for (new i = 0; i < sizeof gCityProperties; i++)
	{
		if (houses != (gCityProperties[i][cpName][0] == 0)) continue;
		new DBResult:r = DB_ExecuteQuery(gDB, "SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM city_property_seeds WHERE seed='%q') AND (SELECT COUNT(*) FROM %s)<%d", gCityProperties[i][cpKey], tableName, limit);
		if (r == DBResult:0) { CityProperty_Exec("ROLLBACK"); return; }
		new pending = DB_GetRowCount(r);
		DB_FreeResultSet(r);
		if (!pending) continue;
		new Float:x = gCityProperties[i][cpX], Float:y = gCityProperties[i][cpY], Float:z = gCityProperties[i][cpZ];
		new t = gCityProperties[i][cpType], price = gCityProperties[i][cpPrice];
		if (houses)
			format(query, sizeof query, "INSERT INTO houses(price,x,y,z,ix,iy,iz,interior) SELECT %d,%f,%f,%f,%f,%f,%f,%d", price,x,y,z,gHouseIntPos[t-1][0],gHouseIntPos[t-1][1],gHouseIntPos[t-1][2],gHouseIntId[t-1]);
		else
			format(query, sizeof query, "INSERT INTO businesses(name,type,price,x,y,z) SELECT '%s',%d,%d,%f,%f,%f", gCityProperties[i][cpName],t,price,x,y,z);
		new guard[256];
		format(guard,sizeof guard," WHERE NOT EXISTS (SELECT 1 FROM %s WHERE oint=0 AND oworld=0 AND abs(x-(%f))<8 AND abs(y-(%f))<8 AND abs(z-(%f))<5)",tableName,x,y,z);
		strcat(query,guard);
		if (!CityProperty_Exec(query)) { CityProperty_Exec("ROLLBACK"); return; }
		format(query,sizeof query,"INSERT INTO city_property_seeds(seed) VALUES('%s')",gCityProperties[i][cpKey]);
		if (!CityProperty_Exec(query)) { CityProperty_Exec("ROLLBACK"); return; }
	}
	if (CityProperty_Exec("COMMIT")) return;
	CityProperty_Exec("ROLLBACK");
}

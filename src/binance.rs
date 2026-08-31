use serde::Deserialize;

const DEPTH_URL: &str = "https://api.binance.com/api/v3/depth";
const ALLOWED_LIMITS: [i32; 9] = [1, 5, 10, 20, 50, 100, 500, 1000, 5000];

#[derive(Debug, thiserror::Error)]
pub enum BinanceError {
    #[error("symbol is empty")]
    EmptySymbol,
    #[error("limit must be one of {ALLOWED_LIMITS:?}")]
    BadLimit,
    #[error("binance rejected the request: {0}")]
    Api(String),
    #[error(transparent)]
    Http(#[from] reqwest::Error),
}

#[derive(Debug, Deserialize)]
pub struct Depth {
    #[serde(rename = "lastUpdateId")]
    pub last_update_id: u64,
    pub bids: Vec<Level>,
    pub asks: Vec<Level>,
}

#[derive(Debug)]
pub struct Level {
    pub price: String,
    pub quantity: String,
}

impl<'de> Deserialize<'de> for Level {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        let pair: Vec<String> = Deserialize::deserialize(deserializer)?;
        match pair.as_slice() {
            [price, quantity, ..] => Ok(Level {
                price: price.clone(),
                quantity: quantity.clone(),
            }),
            _ => Err(serde::de::Error::custom("expected [price, quantity]")),
        }
    }
}

#[derive(Clone)]
pub struct BinanceClient {
    http: reqwest::Client,
}

impl BinanceClient {
    pub fn new() -> Result<Self, reqwest::Error> {
        let http = reqwest::Client::builder()
            .user_agent("bookql/0.1")
            .build()?;
        Ok(Self { http })
    }

    pub async fn depth(&self, symbol: &str, limit: i32) -> Result<(String, Depth), BinanceError> {
        let symbol = normalize_symbol(symbol)?;
        if !ALLOWED_LIMITS.contains(&limit) {
            return Err(BinanceError::BadLimit);
        }

        let response = self
            .http
            .get(DEPTH_URL)
            .query(&[("symbol", symbol.as_str()), ("limit", &limit.to_string())])
            .send()
            .await?;

        let status = response.status();
        let body = response.text().await?;
        if !status.is_success() {
            return Err(BinanceError::Api(body));
        }

        let depth = serde_json::from_str(&body)
            .map_err(|err| BinanceError::Api(format!("bad depth json: {err}; body={body}")))?;
        Ok((symbol, depth))
    }
}

pub fn normalize_symbol(symbol: &str) -> Result<String, BinanceError> {
    let symbol: String = symbol
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .map(|c| c.to_ascii_uppercase())
        .collect();
    if symbol.is_empty() {
        Err(BinanceError::EmptySymbol)
    } else {
        Ok(symbol)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strips_slash_and_uppercases() {
        assert_eq!(normalize_symbol("btc/usdt").unwrap(), "BTCUSDT");
    }

    #[test]
    fn parses_binance_depth() {
        let json = r#"{"lastUpdateId":99,"bids":[["1.5","2.0"]],"asks":[["3.5","4.0"]]}"#;
        let depth: Depth = serde_json::from_str(json).unwrap();
        assert_eq!(depth.last_update_id, 99);
        assert_eq!(depth.bids[0].price, "1.5");
        assert_eq!(depth.asks[0].quantity, "4.0");
    }
}

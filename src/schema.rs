use async_graphql::{Context, Object, Result, SimpleObject};

use crate::binance::BinanceClient;

#[derive(SimpleObject)]
pub struct OrderBook {
    pub symbol: String,
    pub last_update_id: String,
    pub bids: Vec<Level>,
    pub asks: Vec<Level>,
}

#[derive(SimpleObject)]
pub struct Level {
    pub price: String,
    pub quantity: String,
}

pub struct QueryRoot;

#[Object]
impl QueryRoot {
    async fn order_book(
        &self,
        ctx: &Context<'_>,
        symbol: String,
        limit: Option<i32>,
    ) -> Result<OrderBook> {
        let client = ctx.data_unchecked::<BinanceClient>();
        let (symbol, depth) = client.depth(&symbol, limit.unwrap_or(20)).await?;
        Ok(OrderBook {
            symbol,
            last_update_id: depth.last_update_id.to_string(),
            bids: depth
                .bids
                .into_iter()
                .map(|l| Level {
                    price: l.price,
                    quantity: l.quantity,
                })
                .collect(),
            asks: depth
                .asks
                .into_iter()
                .map(|l| Level {
                    price: l.price,
                    quantity: l.quantity,
                })
                .collect(),
        })
    }
}

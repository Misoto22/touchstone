use super::Settle;
use crate::wire::basic::Whole;
use crate::wire::conventions::{Conventions, Runners};

impl Settle for Conventions {}

impl Settle for Runners {
    fn settle(&mut self) {
        for route in self.repositories.iter_mut().flat_map(|place| &mut place.routes) {
            route.differs = route.is_known && route.live != route.value;
        }
        for host in &mut self.hosts {
            let sum = |of: fn(&crate::wire::conventions::RunnersPool) -> Option<Whole>| {
                let told: Vec<i64> = host.pools.iter().filter_map(of).map(|count| count.0).collect();
                (!told.is_empty()).then(|| Whole(told.iter().sum()))
            };
            (host.busy, host.online) = (sum(|pool| pool.busy).unwrap_or_default(), sum(|pool| pool.online));
        }
    }
}

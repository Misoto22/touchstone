use super::Settle;
use crate::wire::outside::{WebsiteReadable, Websites};

/// What a search engine or a model looks for.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum WebsitePoint {
    Shown,
    Sitemap,
    Description,
    Structured,
    Llms,
}

impl WebsiteReadable {
    fn settle(&mut self) {
        let all = [
            (WebsitePoint::Shown, !self.is_hidden),
            (WebsitePoint::Sitemap, self.has_sitemap),
            (WebsitePoint::Description, self.has_description),
            (WebsitePoint::Structured, !self.structured.is_empty()),
            (WebsitePoint::Llms, self.has_llms),
        ];
        self.points = all.iter().filter(|(_, is_there)| *is_there).map(|(point, _)| *point).collect();
        let may = self.readers.iter().filter(|reader| reader.may).count();
        self.share = (self.points.len() + may) as f64 / (all.len() + self.readers.len()) as f64;
        self.is_shut = self.is_hidden || may < self.readers.len();
    }
}

impl Settle for Websites {
    fn settle(&mut self) {
        self.sites.iter_mut().filter_map(|site| site.readable.as_mut()).for_each(WebsiteReadable::settle);
        self.is_asking = self.sites.iter().any(|site| {
            site.problem.is_empty() && (site.readable.is_none() || (!site.property.is_empty() && site.found.is_none()))
        });
    }
}

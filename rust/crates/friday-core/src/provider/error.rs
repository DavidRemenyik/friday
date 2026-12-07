use thiserror::Error;

use crate::account::AccountError;

#[derive(Debug, Error)]
#[non_exhaustive]
pub enum ProviderError {
    #[error("{message}")]
    Message {
        message: String,
        status: Option<u16>,
    },

    #[error(transparent)]
    Account(#[from] AccountError),
}

impl ProviderError {
    pub fn new(message: impl Into<String>) -> Self {
        Self::Message {
            message: message.into(),
            status: None,
        }
    }

    pub fn with_status(message: impl Into<String>, status: u16) -> Self {
        Self::Message {
            message: message.into(),
            status: Some(status),
        }
    }

    pub fn status(&self) -> Option<u16> {
        match self {
            Self::Message { status, .. } => *status,
            Self::Account(AccountError::ServiceError { status, .. }) => Some(*status),
            Self::Account(_) => None,
        }
    }
}

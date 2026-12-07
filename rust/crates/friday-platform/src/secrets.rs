use crate::PlatformError;

pub trait SecretStore: Send + Sync {
    fn read(&self, name: &str) -> Result<Option<Vec<u8>>, PlatformError>;
    fn write(&self, name: &str, data: &[u8]) -> Result<(), PlatformError>;
    fn delete(&self, name: &str) -> Result<(), PlatformError>;
}

//! Error types.
//!
//! PRD §4.6 requires *human* error messages ("人话报错"), never hex error codes.
//! Every `Display` string here is written to be shown directly to a user.

use std::fmt;

/// Result alias used throughout the core.
pub type Result<T> = std::result::Result<T, Error>;

#[derive(Debug)]
pub enum Error {
    /// File could not be opened / read.
    Io(std::io::Error),
    /// The file is not a recognizable MDX/MDD file.
    NotMdict,
    /// The dictionary uses the v3 (MdxBuilder 4.x) container we don't support yet.
    UnsupportedV3,
    /// A commercially-encrypted (RegCode) dictionary — cannot be opened.
    RegCodeEncrypted,
    /// Header XML was malformed / a required attribute was missing.
    BadHeader(String),
    /// A block failed its integrity checksum (corruption or wrong key).
    ChecksumMismatch { block: usize },
    /// An unknown/unsupported compression type byte was found.
    UnsupportedCompression(u8),
    /// The declared encoding is not one we can decode.
    UnsupportedEncoding(String),
    /// Data was shorter than the format requires (truncated file).
    Truncated { context: &'static str },
    /// SQLite / index layer failure.
    Db(rusqlite::Error),
    /// Wikipedia (or other network) failure — callers must treat as "hide the section".
    Network(String),
    /// Anything the core wants to surface with a bespoke message.
    Other(String),
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Error::Io(e) => write!(f, "无法读取文件：{e}"),
            Error::NotMdict => write!(f, "这看起来不是一个 MDX/MDD 词典文件。"),
            Error::UnsupportedV3 => {
                write!(f, "这本词典使用了 v3（MdxBuilder 4.x）格式，暂不支持。")
            }
            Error::RegCodeEncrypted => write!(
                f,
                "这本词典带有商业注册码加密（RegCode），无法打开。"
            ),
            Error::BadHeader(what) => write!(f, "词典头信息无法解析：{what}"),
            Error::ChecksumMismatch { block } => {
                write!(f, "词典数据校验失败（第 {block} 块），文件可能已损坏。")
            }
            Error::UnsupportedCompression(t) => {
                write!(f, "词典使用了暂不支持的压缩方式（类型 {t}）。")
            }
            Error::UnsupportedEncoding(enc) => {
                write!(f, "词典使用了暂不支持的文字编码：{enc}。")
            }
            Error::Truncated { context } => {
                write!(f, "词典文件不完整，在读取「{context}」时意外结束。")
            }
            Error::Db(e) => write!(f, "索引数据库出错：{e}"),
            Error::Network(e) => write!(f, "网络请求失败：{e}"),
            Error::Other(m) => write!(f, "{m}"),
        }
    }
}

impl std::error::Error for Error {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Error::Io(e) => Some(e),
            Error::Db(e) => Some(e),
            _ => None,
        }
    }
}

impl From<std::io::Error> for Error {
    fn from(e: std::io::Error) -> Self {
        Error::Io(e)
    }
}

impl From<rusqlite::Error> for Error {
    fn from(e: rusqlite::Error) -> Self {
        Error::Db(e)
    }
}

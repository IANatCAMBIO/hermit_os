//
//  KPKErrors.m
//  KeePassKit
//
//  Created by Michael Starke on 13.07.13.
//  Copyright (c) 2013 HicknHack Software GmbH. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

#import "KPKErrors.h"
#import "KPKPair.h"

NSString *const KPKErrorDomain = @"com.hicknhack.keepasskit";


NSString *KPKErrorMessageForCode(NSInteger errorCode) {
  static NSDictionary *dict;
  static dispatch_once_t onceToken;
  NSBundle *bundle = [NSBundle bundleForClass:KPKPair.class];
  dispatch_once(&onceToken, ^{
    dict = @{
      @(KPKErrorAESDecryptionFailed)               : NSLocalizedStringFromTableInBundle(@"ERROR_AES_DECRYPTION_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorAESEncryptionFailed)               : NSLocalizedStringFromTableInBundle(@"ERROR_AES_ENCRYPTION_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorAttributeKeyValidationFailed)      : NSLocalizedStringFromTableInBundle(@"ERROR_ATTRIBUTE_KEY_VALIDATION_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorDecryptionFailed)                  : NSLocalizedStringFromTableInBundle(@"ERROR_DECRYPTION_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorEncryptionFailed)                  : NSLocalizedStringFromTableInBundle(@"ERROR_ENCRYPTION_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorIntegrityCheckFailed)              : NSLocalizedStringFromTableInBundle(@"ERROR_INTEGRITY_CHECK_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbCorruptTree)                    : NSLocalizedStringFromTableInBundle(@"ERROR_KDB_CORRUPT_TREE", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbHeaderTruncated)                : NSLocalizedStringFromTableInBundle(@"ERROR_KDB_FILE_HEADER_TRUNCATED", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbInvalidFieldSize)               : NSLocalizedStringFromTableInBundle(@"ERROR_INVALID_FIELD_SIZE", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbInvalidFieldType)               : NSLocalizedStringFromTableInBundle(@"ERROR_INVALID_FIELD_TYPE", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxCorruptedContentStream)        : NSLocalizedStringFromTableInBundle(@"ERROR_KDBX_CORRUPTED_CONTENT_STREAM", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxCorruptedEncryptionStream)     : NSLocalizedStringFromTableInBundle(@"ERROR_KDBX_CORRUPTED_ENCRYPTION_STREAM", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxCorruptedInnerHeader)          : NSLocalizedStringFromTableInBundle(@"ERROR_KDBX_CORRUPTED_INNER_HEADER", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxCorrutpedPublicCustomData)     : NSLocalizedStringFromTableInBundle(@"ERROR_KDBX_CORRUPTED_PUBLIC_CUSTOM_DATA", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxGroupElementMissing)           : NSLocalizedStringFromTableInBundle(@"ERROR_GROUP_ELEMENT_MISSING", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxHeaderHashVerificationFailed)  : NSLocalizedStringFromTableInBundle(@"ERROR_HEADER_HASH_VERIFICATION_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxInvalidHeaderFieldSize)        : NSLocalizedStringFromTableInBundle(@"ERROR_INVALID_HEADER_FIELD_SIZE", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxInvalidHeaderFieldType)        : NSLocalizedStringFromTableInBundle(@"ERROR_INVALID_HEADER_FIELD_TYPE", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxInvalidInnerHeaderFieldType)   : NSLocalizedStringFromTableInBundle(@"ERROR_KDBX_INVALID_INNER_HEADER_FIELD", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxInvalidKeyDerivationData)      : NSLocalizedStringFromTableInBundle(@"ERROR_KDBX_INVALID_KEY_DERIVATION_DATA", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeePassFileElementMissing)     : NSLocalizedStringFromTableInBundle(@"ERROR_KEEPASSFILE_ELEMENT_MISSING", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyMetaElementMissing)         : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_WITHOUT_META_ELEMENT", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyKeyFileElementMissing)      : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_WITHOUT_KEYFILE_ELEMENT", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyHashAttributeMissing)       : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_WITHOUT_HASH_ATTRIBUTE", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyHashAttributeWrongSize)     : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_WRONG_HASH_SIZE", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyDataCorrupted)              : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_CORRUPTED", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyDataElementMissing)         : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_WITHOUT_DATA_ELEMENT", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyDataParsingError)           : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_DATA_PARSING_ERROR", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyKeyElementMissing)          : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_WITHOUT_KEY_ELEMENT", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxKeyUnsupportedVersion)         : NSLocalizedStringFromTableInBundle(@"ERROR_XML_KEYFILE_UNSUPPORTED_VERSION", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxMalformedXmlStructure)         : NSLocalizedStringFromTableInBundle(@"ERRROR_XML_STRUCUTRE_MALFORMED", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxMetaElementMissing)            : NSLocalizedStringFromTableInBundle(@"ERROR_META_ELEMENT_MISSING", @"KeePassKit", bundle, @""),
      @(KPKErrorKdbxRootElementMissing)            : NSLocalizedStringFromTableInBundle(@"ERROR_ROOT_ELEMENT_MISSING", @"KeePassKit", bundle, @""),
      @(KPKErrorKeyDerivationFailed)               : NSLocalizedStringFromTableInBundle(@"ERROR_KEY_DERIVATION_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorNoData)                            : NSLocalizedStringFromTableInBundle(@"ERROR_NO_DATA", @"KeePassKit", bundle, @""),
      @(KPKErrorNoKeyData)                         : NSLocalizedStringFromTableInBundle(@"ERROR_NO_KEY_DATA", @"KeePassKit", bundle, @""),
      @(KPKErrorNoXmlData)                         : NSLocalizedStringFromTableInBundle(@"ERROR_NO_XML_DATA", @"KeePassKit", bundle, @""),
      @(KPKErrorPasswordAndOrKeyfileWrong)         : NSLocalizedStringFromTableInBundle(@"ERROR_PASSWORD_OR_KEYFILE_WRONG", @"KeePassKit", bundle, @""),
      @(KPKErrorUnknownFileFormat)                 : NSLocalizedStringFromTableInBundle(@"ERROR_UNKNOWN_FILE_FORMAT", @"KeePassKit", bundle, @""),
      @(KPKErrorUnsupportedCipher)                 : NSLocalizedStringFromTableInBundle(@"ERROR_UNSUPPORTED_CIPHER", @"KeePassKit", bundle, @""),
      @(KPKErrorUnsupportedCompressionAlgorithm)   : NSLocalizedStringFromTableInBundle(@"ERROR_UNSUPPORTED_KDBX_COMPRESSION_ALGORITHM", @"KeePassKit", bundle, @""),
      @(KPKErrorUnsupportedDatabaseVersion)        : NSLocalizedStringFromTableInBundle(@"ERROR_UNSUPPORTED_DATABASER_VERSION", @"KeePassKit", bundle, @""),
      @(KPKErrorUnsupportedKeyDerivation)          : NSLocalizedStringFromTableInBundle(@"ERROR_UNSUPPORTED_KEYDERIVATION", @"KeePassKit", bundle, @""),
      @(KPKErrorUnsupportedRandomStream)           : NSLocalizedStringFromTableInBundle(@"ERROR_UNSUPPORTED_KDBX_RANDOM_STREAM", @"KeePassKit", bundle, @""),
      @(KPKErrorWindowTitleFormatValidationFailed) : NSLocalizedStringFromTableInBundle(@"ERROR_WINDOW_TITLE_VALIDATION_FAILED", @"KeePassKit", bundle, @""),
      @(KPKErrorWrongIVVectorSize)                 : NSLocalizedStringFromTableInBundle(@"ERROR_INVALID_HEADER_IV_SIZE", @"KeePassKit", bundle, @"")
    };
  });
  NSString *msg = dict[@(errorCode)];
  return msg ? msg : NSLocalizedStringFromTableInBundle(@"ERROR_UNKNOWN_ERROR_CODE", @"KeePassKit", bundle, @"Error message for unknown error code");
}

void KPKCreateError( NSError * __autoreleasing *errorPtr, NSInteger errorCode) {
  if(errorPtr == NULL) {
    return; // no valid error pointer
  }
  *errorPtr = [NSError errorWithDomain:KPKErrorDomain code:errorCode userInfo:@{ NSLocalizedDescriptionKey: KPKErrorMessageForCode(errorCode) }];
}

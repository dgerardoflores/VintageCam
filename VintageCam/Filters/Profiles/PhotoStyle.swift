import Foundation

enum PhotoStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case originalVintage, softPortrait, goldenHour, pastelGarden, cocoa, roseFilm
    case cinemaTeal, nightCity, compactFlash, polaroid600, airyCream, faded2000, silverMono, noir, unfiltered
    case golden35, porcelain, nightFlash, instantSoft, chrome80, muted400, tokyoNight, sundayFilm, silverGrain, editorial160

    var id: String { rawValue }
    var supportsAdaptive: Bool { self != .unfiltered }
    var name: String {
        switch self {
        case .unfiltered: return "Sin filtro"
        case .originalVintage: return "Vintage original"
        case .softPortrait: return "Retrato suave"
        case .goldenHour: return "Luz dorada"
        case .pastelGarden: return "Jardín pastel"
        case .cocoa: return "Café"
        case .roseFilm: return "Rosa película"
        case .cinemaTeal: return "Cine turquesa"
        case .nightCity: return "Noche urbana"
        case .compactFlash: return "Cámara compacta"
        case .polaroid600: return "Polaroid 600"
        case .airyCream: return "Crema luminosa"
        case .faded2000: return "Retro 2000"
        case .silverMono: return "Plata B&N"
        case .noir: return "Noir B&N"
        case .golden35: return "Golden 35"
        case .porcelain: return "Porcelain"
        case .nightFlash: return "Night Flash"
        case .instantSoft: return "Instant Soft"
        case .chrome80: return "Chrome 80"
        case .muted400: return "Muted 400"
        case .tokyoNight: return "Tokyo Night"
        case .sundayFilm: return "Sunday Film"
        case .silverGrain: return "Silver Grain"
        case .editorial160: return "Editorial 160"
        }
    }
    var description: String {
        switch self {
        case .unfiltered: return "Conserva los colores de la imagen."
        case .originalVintage: return "Cálido, grano fino y negros suaves."
        case .softPortrait: return "Piel cálida y contraste delicado."
        case .goldenHour: return "Ámbar y luz cálida para viajes y atardeceres."
        case .pastelGarden: return "Verdes suaves y colores pastel."
        case .cocoa: return "Marrones profundos y color apagado."
        case .roseFilm: return "Un matiz rosa suave y grano fino."
        case .cinemaTeal: return "Sombras azul verdoso y luces cálidas."
        case .nightCity: return "Azules fríos y contraste marcado."
        case .compactFlash: return "Color directo y contraste de cámara compacta."
        case .polaroid600: return "Color instantáneo cálido, sombras suaves y luz cremosa."
        case .airyCream: return "Luminosidad suave y blancos crema."
        case .faded2000: return "Color nostálgico, grano y negros levantados."
        case .silverMono: return "Blanco y negro con tonos medios suaves."
        case .noir: return "Blanco y negro intenso y viñeta marcada."
        case .golden35: return "Ámbar luminoso, piel natural y sombras profundas."
        case .porcelain: return "Retrato suave, blancos limpios y textura delicada."
        case .nightFlash: return "Flash directo, negros firmes y luces cálidas."
        case .instantSoft: return "Pasteles instantáneos con luces cremosas."
        case .chrome80: return "Color intenso, sombras profundas y luces claras."
        case .muted400: return "Color discreto y negros suaves con detalle."
        case .tokyoNight: return "Azules fríos y neones magenta en las luces."
        case .sundayFilm: return "Calidez suave para fotos cotidianas."
        case .silverGrain: return "Blanco y negro con grano marcado y medios ricos."
        case .editorial160: return "Retrato editorial limpio y contraste delicado."
        }
    }
    // Colores de muestra mientras se prepara la miniatura de la foto.
    var swatch: UInt32 {
        switch self {
        case .unfiltered: return 0xB6B6B6
        case .originalVintage: return 0xA56E48
        case .softPortrait: return 0xD4A18A
        case .goldenHour: return 0xDA963C
        case .pastelGarden: return 0x9BBE91
        case .cocoa: return 0x704632
        case .roseFilm: return 0xD48B9F
        case .cinemaTeal: return 0x368B89
        case .nightCity: return 0x385475
        case .compactFlash: return 0xA79072
        case .polaroid600: return 0xC08B5E
        case .airyCream: return 0xE4D2B1
        case .faded2000: return 0xB69980
        case .silverMono: return 0x999999
        case .noir: return 0x343434
        case .golden35: return 0xBD7840
        case .porcelain: return 0xD5B4A9
        case .nightFlash: return 0x735754
        case .instantSoft: return 0xD5B7A0
        case .chrome80: return 0x45899A
        case .muted400: return 0x8F8978
        case .tokyoNight: return 0x605A91
        case .sundayFilm: return 0xC29263
        case .silverGrain: return 0x888888
        case .editorial160: return 0xB3A295
        }
    }

}

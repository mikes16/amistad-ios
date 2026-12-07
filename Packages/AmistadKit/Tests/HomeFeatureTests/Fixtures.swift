enum Fixtures {
    /// Respuesta de `Home` sin sesión, con la forma exacta de `Data/Operations/Home.graphql`. Escrita a mano,
    /// con valores reales; las respuestas generadas del schema están en `Responses/`.
    static let home = #"""
    {
      "data": {
        "live": {
          "isLive": false,
          "watchUrl": "https://www.youtube.com/@amistad/live",
          "youtubeVideoId": null,
          "nextGathering": { "eventId": "ev_1", "startsAt": "2026-12-13T11:00:00-06:00", "title": { "es": "Reunión general", "en": null } }
        },
        "announcements": {
          "unreadCount": null,
          "nodes": [
            {
              "id": "an_1",
              "title": { "es": "Cambio de horario", "en": null },
              "body": { "es": "Este domingo la segunda reunión empieza a la 1:00 p.m.", "en": null },
              "categoryId": null,
              "categoryName": null,
              "eventId": null,
              "link": "https://somosamistad.org/a/an_1",
              "read": null,
              "sentAt": "2026-12-06T10:00:00.000Z"
            }
          ],
          "pageInfo": { "endCursor": "c1", "hasNextPage": true }
        },
        "messages": {
          "nodes": [
            {
              "id": "m_1",
              "title": "Una fe que camina",
              "kind": "message",
              "thumbnailUrl": "https://i.ytimg.com/vi/abc/hqdefault.jpg",
              "durationSeconds": 2520,
              "publishedAt": "2026-12-06T19:00:00Z",
              "url": "https://www.youtube.com/watch?v=abc",
              "youtubeVideoId": "abc"
            }
          ],
          "pageInfo": { "endCursor": null, "hasNextPage": false }
        },
        "seriesList": {
          "nodes": [ { "id": "s_1", "title": "Santiago", "coverUrl": null, "itemCount": 6, "youtubePlaylistId": "PL123" } ],
          "pageInfo": { "endCursor": null, "hasNextPage": false }
        },
        "events": {
          "nodes": [
            {
              "id": "ev_1",
              "title": { "es": "Reunión general", "en": "Sunday gathering" },
              "summary": null,
              "imageUrl": null,
              "startsOn": "2026-12-13",
              "endsOn": "2026-12-13",
              "status": "published",
              "type": "un_tipo_nuevo",
              "category": { "id": "c_1", "name": { "es": "Toda la iglesia", "en": null } },
              "location": {
                "name": { "es": "Amistad Saltillo", "en": null },
                "room": null,
                "address": "Blvd. Ejemplo 100, Saltillo",
                "mapsUrl": "https://maps.example.org/amistad"
              },
              "days": [
                { "id": "d_1", "date": "2026-12-13", "startTime": "11:00", "secondStartTime": "13:00", "endTime": null, "isGeneralMeeting": true }
              ]
            }
          ],
          "pageInfo": { "endCursor": null, "hasNextPage": false }
        },
        "groups": {
          "nodes": [
            { "id": "g_1", "name": "Matrimonios Norte", "type": "small_group", "zone": "Norte", "weekday": 3, "time": "20:00", "place": null, "leaderName": "Familia Garza" }
          ],
          "pageInfo": { "endCursor": null, "hasNextPage": false }
        },
        "config": {
          "version": 12,
          "maintenance": { "active": false, "message": null },
          "update": {
            "required": false,
            "recommended": false,
            "minVersion": "1.0.0",
            "recommendedVersion": "1.0.0",
            "latestVersion": "1.0.0",
            "remindAfterDays": 7,
            "storeUrl": null,
            "message": null
          },
          "features": { "familySharing": true, "giving": true, "groups": true, "guestRegistration": true, "registration": true, "wallet": false },
          "home": {
            "sections": ["announcement", "nextGathering"],
            "shortcuts": [ { "icon": "gift", "link": "https://somosamistad.org/dar", "label": { "es": "Dar", "en": "Give" } } ]
          },
          "texts": { "privacyUrl": null, "termsUrl": null, "supportPhone": null },
          "settings": [ { "key": "giving", "value": { "clabe": "012345678901234567", "bank": "Banco" } } ]
        }
      }
    }
    """#
}
